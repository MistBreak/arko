#!/usr/bin/env python3
import gzip
import json
import pathlib
import struct
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import rebrand_chromium_paks as rebrand


def build_v5_pak(entries, aliases=(), encoding=1):
    count = len(entries)
    head = 12 + (count + 1) * 6 + len(aliases) * 4
    rows = bytearray()
    payload = bytearray()
    offset = head
    for rid, blob in entries:
        rows += struct.pack("<HI", rid, offset)
        payload += blob
        offset += len(blob)
    rows += struct.pack("<HI", 0, offset)
    alias_bytes = b"".join(struct.pack("<HH", rid, index) for rid, index in aliases)
    header = struct.pack("<IIHH", 5, encoding, count, len(aliases))
    return header + bytes(rows) + alias_bytes + bytes(payload)


def read_v5_entries(data):
    count, head, table = rebrand.unpack_v5(data)
    aliases_raw = data[12 + (count + 1) * 6:head]
    aliases = [struct.unpack_from("<HH", aliases_raw, offset) for offset in range(0, len(aliases_raw), 4)]
    out = {}
    for i in range(count):
        rid = table[i][0]
        _, body = rebrand.decode_entry(data[table[i][1]:table[i + 1][1]])
        out[rid] = body
    return out, aliases


SAMPLE_WEBSTORE_JS = (
    b"(() => {\n"
    b"  const PROMO_POPUP_SELECTOR = 'header > [aria-labelledby=promo-header]';\n"
    b"  const SWITCH_NAG_SELECTOR =\n"
    b"      'main section div:has(> div > div > button[jslog^=\"276336;\"])';\n"
    b"  const CHROME_NAME_REGEX = /\\b(?:Google\\s)?Chrome\\b/;\n"
    b"  const removeChromeNags = () => {\n"
    b"    document.querySelector(PROMO_POPUP_SELECTOR)?.remove();\n"
    b"    document.querySelector(SWITCH_NAG_SELECTOR)?.remove();\n"
    b"  };\n"
    b"  const replaceDownloadButtonText = (el) => {\n"
    b"    if (el.nodeType === Node.TEXT_NODE) {\n"
    b"      const replacement = el.nodeValue.replace(CHROME_NAME_REGEX, 'Ardia');\n"
    b"      if (replacement === el.nodeValue) {\n"
    b"        return false;\n"
    b"      }\n"
    b"      el.nodeValue = replacement;\n"
    b"      return true;\n"
    b"    }\n"
    b"    return Array.from(el.childNodes).some(replaceDownloadButtonText);\n"
    b"  };\n"
    b"  const getDownloadButton = (section) => {\n"
    b"    return Array.from(section?.querySelectorAll('button') ?? [])\n"
    b"        .find((button) => button.textContent.includes('Chrome'));\n"
    b"  };\n"
    b"  const changeDownloadButtonText = () => {\n"
    b"    const mainTitles = document.querySelectorAll('main section h1');\n"
    b"    for (const mainTitleEl of mainTitles) {\n"
    b"      const downloadButton =\n"
    b"          getDownloadButton(mainTitleEl.parentElement?.parentElement);\n"
    b"      if (downloadButton && replaceDownloadButtonText(downloadButton)) {\n"
    b"        break;\n"
    b"      }\n"
    b"    }\n"
    b"  };\n"
    b"  window.addEventListener('load', changeDownloadButtonText, {once: true});\n"
    b"})();\n"
)


class RebrandChromiumPaksTests(unittest.TestCase):
    def test_rebrands_gzipped_webstore_and_locale_paks_preserving_aliases_and_safe_substrings(self):
        with tempfile.TemporaryDirectory() as scratch:
            fw = pathlib.Path(scratch) / "Chromium Framework.framework"
            res = fw / "Versions/A/Resources"
            (res / "zh_CN.lproj").mkdir(parents=True)
            (fw / "Versions/Current").symlink_to("A")
            (fw / "Resources").symlink_to("Versions/Current/Resources")

            resources_pak = build_v5_pak([
                (14291, gzip.compress(SAMPLE_WEBSTORE_JS, compresslevel=9, mtime=0)),
                (14292, gzip.compress(b"console.warn('Ardia: unverified Chrome eligibility check');", compresslevel=9, mtime=0)),
                (20482, gzip.compress(b"<cr-dialog id=\"clearAvatarDialog\"></cr-dialog>", compresslevel=9, mtime=0)),
                (39413, gzip.compress(b"let href='https://github.com/mantrakp04/ardia/issues/new';", compresslevel=9, mtime=0)),
            ], aliases=[(40000, 0), (40001, 2)])
            locale_pak = build_v5_pak([
                (102, "Ardia".encode("utf-8")),
                (1072, "正在添加到 Ardia…".encode("utf-8")),
                (1089, "“$1”已添加到 Ardia".encode("utf-8")),
                (8841, "Ask a parent or guardian before continuing".encode("utf-8")),
                (9000, "dangerous$1Ardia and Ardiain asetukset".encode("utf-8")),
                (35454, 'Go to <a href="chrome://extensions">ardia://extensions</a> or <a href="ardia://policy">ardia://policy</a>'.encode("utf-8")),
                (36000, "https://example.com/Ardia/docs and ArdiaCore".encode("utf-8")),
            ], aliases=[(103, 0), (9999, 5)])

            (res / "resources.pak").write_bytes(resources_pak)
            (res / "zh_CN.lproj/locale.pak").write_bytes(locale_pak)

            with self.assertRaisesRegex(ValueError, "still carries upstream Ardia branding"):
                rebrand.verify_tree(fw)

            self.assertEqual(rebrand.rebrand_tree(fw), 2)
            rebrand.verify_tree(fw)
            first_resources = (res / "resources.pak").read_bytes()
            first_locale = (res / "zh_CN.lproj/locale.pak").read_bytes()
            self.assertEqual(rebrand.rebrand_tree(fw), 0)
            self.assertEqual((res / "resources.pak").read_bytes(), first_resources)
            self.assertEqual((res / "zh_CN.lproj/locale.pak").read_bytes(), first_locale)

            res_entries, res_aliases = read_v5_entries(first_resources)
            self.assertEqual(res_aliases, [(40000, 0), (40001, 2)])
            self.assertIn(b"'Arko'", res_entries[14291])
            self.assertNotIn(b"Ardia", res_entries[14291])
            self.assertEqual(res_entries[14292], b"console.warn('Arko: unverified Chrome eligibility check');")
            self.assertEqual(res_entries[20482], b"<cr-dialog id=\"clearAvatarDialog\"></cr-dialog>")
            self.assertEqual(res_entries[39413], b"let href='https://github.com/MistBreak/arko/issues/new';")

            loc_entries, loc_aliases = read_v5_entries(first_locale)
            self.assertEqual(loc_aliases, [(103, 0), (9999, 5)])
            self.assertEqual(loc_entries[102].decode("utf-8"), "Arko")
            self.assertEqual(loc_entries[1072].decode("utf-8"), "正在添加到 Arko…")
            self.assertEqual(loc_entries[1089].decode("utf-8"), "“$1”已添加到 Arko")
            self.assertEqual(loc_entries[8841].decode("utf-8"), "Ask a parent or guardian before continuing")
            self.assertEqual(loc_entries[9000].decode("utf-8"), "dangerous$1Arko and Arkoin asetukset")
            self.assertEqual(
                loc_entries[35454].decode("utf-8"),
                'Go to <a href="chrome://extensions">arko://extensions</a> or <a href="ardia://policy">arko://policy</a>',
            )
            self.assertEqual(loc_entries[36000].decode("utf-8"), "https://example.com/Ardia/docs and ArdiaCore")

    def test_rewritten_webstore_script_relabels_zh_en_and_linux_ardia_buttons_without_touching_unrelated_buttons(self):
        rewritten = rebrand.transform_entry(SAMPLE_WEBSTORE_JS).decode("utf-8")
        harness = """
const listeners = [];
const makeText = (value) => ({ nodeType: 3, nodeValue: value, childNodes: [] });
const makeButton = (label) => {
  const span = {
    nodeType: 1,
    childNodes: [makeText(label)],
    get textContent() { return this.childNodes.map((n) => n.nodeValue).join(""); },
  };
  return {
    nodeType: 1,
    childNodes: [span],
    get textContent() { return this.childNodes.map((n) => n.textContent).join(""); },
  };
};
const makeSection = (...labels) => {
  const buttons = labels.map(makeButton);
  const section = {
    querySelectorAll: (sel) => sel === "button" ? buttons : [],
  };
  const wrapper = { parentElement: section };
  const h1 = { parentElement: wrapper };
  return { h1, buttons };
};
const zhSection = makeSection("添加至 Chrome", "添加到 Ardia 中");
const enSection = makeSection("Add to Chrome", "Remove from Ardia");
const footerButton = makeButton("试用 Chrome 企业核心版");
globalThis.Node = { TEXT_NODE: 3 };
globalThis.window = { addEventListener: (ev, fn) => { if (ev === "load") listeners.push(fn); } };
globalThis.document = {
  readyState: "complete",
  querySelector: () => null,
  querySelectorAll: (sel) => sel === "main section h1" ? [zhSection.h1, enSection.h1] : [],
};
""" + rewritten + """
for (const fn of listeners) fn();
console.log(JSON.stringify({
  zh: zhSection.buttons.map((b) => b.textContent),
  en: enSection.buttons.map((b) => b.textContent),
  footer: footerButton.textContent,
}));
"""
        run = subprocess.run(["node", "-e", harness], capture_output=True, text=True, check=True, timeout=15)
        result = json.loads(run.stdout)
        self.assertEqual(result["zh"], ["添加至 Arko", "添加到 Arko 中"])
        self.assertEqual(result["en"], ["Add to Arko", "Remove from Arko"])
        self.assertEqual(result["footer"], "试用 Chrome 企业核心版")

    def test_linux_locales_layout_and_stub_handling(self):
        with tempfile.TemporaryDirectory() as scratch:
            runtime = pathlib.Path(scratch) / "runtime"
            (runtime / "locales").mkdir(parents=True)
            (runtime / "resources.pak").write_bytes(b"runtime")
            (runtime / "locales/en-US.pak").write_bytes(b"locale")
            self.assertEqual(rebrand.rebrand_tree(runtime), 0)
            with self.assertRaisesRegex(ValueError, "not a valid DataPack v5"):
                rebrand.verify_tree(runtime)

            (runtime / "resources.pak").write_bytes(b"legacy Ardia non-v5")
            with self.assertRaisesRegex(ValueError, "unsupported DataPack carrying upstream branding"):
                rebrand.rebrand_tree(runtime)

            (runtime / "resources.pak").write_bytes(build_v5_pak([(1, b"clean")]))
            (runtime / "locales/en-US.pak").write_bytes(build_v5_pak([(102, b"Ardia")]))
            self.assertEqual(rebrand.rebrand_tree(runtime), 1)
            rebrand.verify_tree(runtime)
            entries, _ = read_v5_entries((runtime / "locales/en-US.pak").read_bytes())
            self.assertEqual(entries[102], b"Arko")


if __name__ == "__main__":
    unittest.main()

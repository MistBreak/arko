#!/usr/bin/env python3
import argparse
import gzip
import os
import pathlib
import re
import struct
import sys

GZIP_MAGIC = b"\x1f\x8b"
RULE_REPO = re.compile(rb"https://github\.com/(?:mantrakp04|ardia-browser)/ardia\b")
RULE_SCHEME = re.compile(rb'(?<!href=")(?<!href=\x27)ardia://')
RULE_NAME = re.compile(rb"(?:(?<=\$[1-9])|(?<![/._0-9]))Ardia(?![A-Z0-9_])")
LEFTOVER_BRAND = re.compile(rb"(?<![/._])Ardia(?![A-Z0-9_])|(?<!href=\")(?<!href=\x27)ardia://|https://github\.com/(?:mantrakp04|ardia-browser)/ardia\b")
WEBSTORE_REGEX = b"const CHROME_NAME_REGEX = /\\b(?:Google\\s)?Chrome\\b/;"
WEBSTORE_REGEX_NEXT = b"const CHROME_NAME_REGEX = /\\b(?:(?:Google\\s)?Chrome|\\x41rdia)\\b/g;"
WEBSTORE_NODES = b"Array.from(el.childNodes).some(replaceDownloadButtonText)"
WEBSTORE_NODES_NEXT = b"Array.from(el.childNodes).filter(replaceDownloadButtonText).length > 0"
WEBSTORE_LOOP = re.compile(
    rb"const getDownloadButton = \(section\) => \{\s*"
    rb"return Array\.from\(section\?\.querySelectorAll\('button'\) \?\? \[\]\)\s*"
    rb"\.find\(\(button\) => button\.textContent\.includes\('Chrome'\)\);\s*"
    rb"\};\s*"
    rb"const changeDownloadButtonText = \(\) => \{\s*"
    rb"const mainTitles = document\.querySelectorAll\('main section h1'\);\s*"
    rb"for \(const mainTitleEl of mainTitles\) \{\s*"
    rb"const downloadButton =\s*"
    rb"getDownloadButton\(mainTitleEl\.parentElement\?\.parentElement\);\s*"
    rb"if \(downloadButton && replaceDownloadButtonText\(downloadButton\)\) \{\s*"
    rb"break;\s*"
    rb"\}\s*"
    rb"\}\s*"
    rb"\};"
)
WEBSTORE_LOOP_NEXT = (
    b"const changeDownloadButtonText = () => {\n"
    b"    for (const mainTitleEl of document.querySelectorAll('main section h1')) {\n"
    b"      const section = mainTitleEl.parentElement?.parentElement;\n"
    b"      for (const button of section?.querySelectorAll('button') ?? []) {\n"
    b"        if (button.textContent.includes('Chrome') || button.textContent.includes('\\x41rdia')) {\n"
    b"          replaceDownloadButtonText(button);\n"
    b"        }\n"
    b"      }\n"
    b"    }\n"
    b"  };"
)


def resolve_resources_dir(target):
    root = pathlib.Path(target)
    current = root / "Versions/Current/Resources"
    if current.is_dir():
        return current
    nested = root / "Resources"
    if nested.is_dir() and ((nested / "resources.pak").is_file() or any(nested.glob("*.lproj/locale.pak"))):
        return nested
    return root


def pak_files_in(base):
    files = []
    main_pak = base / "resources.pak"
    if main_pak.is_file():
        files.append(main_pak)
    files.extend(sorted(base.glob("*.lproj/locale.pak")))
    locales_dir = base / "locales"
    if locales_dir.is_dir():
        files.extend(sorted(locales_dir.glob("*.pak")))
    return files


def unpack_v5(data):
    if len(data) < 18:
        return None
    version, encoding, count, aliases = struct.unpack_from("<IIHH", data, 0)
    if version != 5 or encoding not in (0, 1, 2):
        return None
    head = 12 + (count + 1) * 6 + aliases * 4
    if len(data) < head:
        return None
    table = [struct.unpack_from("<HI", data, 12 + i * 6) for i in range(count + 1)]
    if table[0][1] != head or table[count][1] != len(data):
        return None
    for i in range(count):
        if table[i][1] > table[i + 1][1]:
            return None
    return count, head, table


def transform_entry(body):
    out = body
    if b"CHROME_NAME_REGEX" in out and b"replaceDownloadButtonText" in out:
        out = out.replace(WEBSTORE_REGEX, WEBSTORE_REGEX_NEXT)
        out = out.replace(WEBSTORE_NODES, WEBSTORE_NODES_NEXT)
        out = WEBSTORE_LOOP.sub(lambda _: WEBSTORE_LOOP_NEXT, out)
    out = RULE_REPO.sub(b"https://github.com/MistBreak/arko", out)
    out = RULE_SCHEME.sub(b"arko://", out)
    out = RULE_NAME.sub(b"Arko", out)
    return out


def decode_entry(raw):
    if len(raw) >= 2 and raw[:2] == GZIP_MAGIC:
        try:
            return True, gzip.decompress(raw)
        except OSError:
            return False, raw
    return False, raw


def rebrand_pak_bytes(data, path):
    parsed = unpack_v5(data)
    if parsed is None:
        if b"Ardia" in data or b"ardia" in data:
            raise ValueError(f"{path}: unsupported DataPack carrying upstream branding")
        return None
    if GZIP_MAGIC not in data and b"Ardia" not in data and b"ardia" not in data:
        return None
    count, head, table = parsed
    entries = []
    changed = False
    for i in range(count):
        rid = table[i][0]
        raw = data[table[i][1]:table[i + 1][1]]
        is_gzip = len(raw) >= 2 and raw[:2] == GZIP_MAGIC
        if not is_gzip and b"Ardia" not in raw and b"ardia" not in raw:
            entries.append((rid, raw))
            continue
        compressed, body = decode_entry(raw)
        if b"Ardia" not in body and b"ardia" not in body:
            entries.append((rid, raw))
            continue
        updated = transform_entry(body)
        if updated == body:
            entries.append((rid, raw))
            continue
        changed = True
        encoded = gzip.compress(updated, compresslevel=9, mtime=0) if compressed else updated
        entries.append((rid, encoded))
    if not changed:
        return None
    offset = head
    rows = bytearray()
    payload = bytearray()
    for rid, blob in entries:
        rows += struct.pack("<HI", rid, offset)
        payload += blob
        offset += len(blob)
    rows += struct.pack("<HI", 0, offset)
    alias_bytes = data[12 + (count + 1) * 6:head]
    rebuilt = data[:12] + bytes(rows) + alias_bytes + bytes(payload)
    checked = unpack_v5(rebuilt)
    if checked is None:
        raise ValueError(f"{path}: rebuilt DataPack failed structural validation")
    _, _, check_table = checked
    for i, (rid, blob) in enumerate(entries):
        got = rebuilt[check_table[i][1]:check_table[i + 1][1]]
        if check_table[i][0] != rid or got != blob:
            raise ValueError(f"{path}: resource {rid} mismatch after DataPack rebuild")
    return rebuilt


def rebrand_pak_file(path):
    target = pathlib.Path(path)
    data = target.read_bytes()
    rebuilt = rebrand_pak_bytes(data, target)
    if rebuilt is None:
        return False
    mode = target.stat().st_mode & 0o777
    tmp = target.with_name(f".{target.name}.rebrand-{os.getpid()}")
    try:
        tmp.write_bytes(rebuilt)
        os.chmod(tmp, mode)
        os.replace(tmp, target)
    finally:
        if tmp.exists():
            tmp.unlink()
    return True


def rebrand_tree(target):
    base = resolve_resources_dir(target)
    changed = 0
    for pak in pak_files_in(base):
        if rebrand_pak_file(pak):
            changed += 1
    return changed


def verify_tree(target):
    base = resolve_resources_dir(target)
    main_pak = base / "resources.pak"
    if not main_pak.is_file():
        raise ValueError(f"{base}: missing resources.pak")
    files = pak_files_in(base)
    if len(files) < 2:
        raise ValueError(f"{base}: missing locale pak files")
    for pak in files:
        data = pak.read_bytes()
        parsed = unpack_v5(data)
        if parsed is None:
            raise ValueError(f"{pak}: not a valid DataPack v5")
        count, _, table = parsed
        for i in range(count):
            rid = table[i][0]
            _, body = decode_entry(data[table[i][1]:table[i + 1][1]])
            if transform_entry(body) != body or LEFTOVER_BRAND.search(body):
                raise ValueError(f"{pak}: resource {rid} still carries upstream Ardia branding")


def main(argv=None):
    parser = argparse.ArgumentParser(prog="rebrand_chromium_paks.py")
    parser.add_argument("--verify", action="store_true")
    parser.add_argument("target")
    args = parser.parse_args(argv)
    try:
        if args.verify:
            verify_tree(args.target)
        else:
            rebrand_tree(args.target)
    except ValueError as error:
        print(f"rebrand_chromium_paks: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

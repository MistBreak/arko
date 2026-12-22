#!/usr/bin/env python3
import argparse
import atexit
import json
import plistlib
import re
import shutil
import subprocess
import tempfile
import uuid
from pathlib import Path

from PIL import Image, ImageChops, ImageColor, ImageFilter, ImageOps, ImageStat

ROOT = Path(__file__).resolve().parents[3]
MAC = ROOT / "crates/arko-app/resources"
IPHONE = ROOT / "apps/iphone"
IOS = IPHONE / "App/Assets.xcassets"
IOS_ICON = IPHONE / "App/AppIcon.icon"
IOS_ONBOARDING_PREVIEW = IPHONE / "ArkoUI/Sources/ArkoOnboarding/Resources/Onboarding.xcassets/AppIconPreview.imageset/AppIconPreview.png"
RES = ROOT / "packages/phone/android/res-launcher"
SOURCE = Path(__file__).parent / "source"
ICTOOL = Path("/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool")
PARTS = ("back", "front", "sun")
SUN = "FCF3DF B86652"
LZ = Image.Resampling.LANCZOS
PALETTES = {
    "default": ("251D20 171216", "9DC2B7 283F4B", "699396 1E2B38", SUN),
    "midnight": ("1F2D3F 0B1320", "A9C8DF 385D7D", "5C86AD 1C3554", "FDF3DC C47958"),
    "daylight": ("F6ECE2 E5D1BF", "D9B29B 8E5E63", "9B687A 4A3852", "FFF5DF C87453"),
    "plum": ("ECCFE0 A8749A", "F8DCEB A66F98", "7E4D77 38243F", "FDF2DA C97E5B"),
    "ocean": ("A8D8EE 4679B9", "CEEFFB 5E99BE", "286196 112F58", "FDF4DD C87F5A"),
    "mono": ("DFE3E8 BEC5CD", "CFD4D8 7E868D", "4D5358 191C20", "F4F6F8 9EA3AA"),
    "noir": ("2B2C30 0D0F13", "DCDFE3 8A8E95", "767A80 35383E", "FFFFFF B8BDC4"),
}

_TOOLS_CACHE = None
_MARK_PATHS = None


def _mark_paths():
    global _MARK_PATHS
    if _MARK_PATHS is None:
        svg = (ROOT / "apps/site/src/assets/arko-mark.svg").read_text()
        _MARK_PATHS = {
            part: re.search(rf'<path id="{part}" d="([^"]+)"', svg).group(1)
            for part in PARTS
        }
    return _MARK_PATHS


def _vector_layer_svg(part, colors):
    top, bottom = colors.split()
    coords = {
        "sun": 'x1="52%" y1="15%" x2="24%" y2="63%"',
        "back": 'x1="18%" y1="62%" x2="54%" y2="80%"',
        "front": 'x1="86%" y1="62%" x2="28%" y2="82%"',
    }[part]
    stops = (
        f'<stop offset="0%" stop-color="#{top}"/>'
        f'<stop offset="100%" stop-color="#{bottom}"/>'
    )
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024" fill="none">'
        f'<defs><linearGradient id="g" {coords}>{stops}</linearGradient></defs>'
        f'<path d="{_mark_paths()[part]}" fill="url(#g)"/>'
        "</svg>\n"
    )


def _capture_tools():
    global _TOOLS_CACHE
    if _TOOLS_CACHE is not None:
        return _TOOLS_CACHE
    work = Path(tempfile.mkdtemp(prefix="arko-icon-tools-"))
    atexit.register(shutil.rmtree, work, True)
    stub_src = work / "stub.c"
    stub_src.write_text("int main(void){return 0;}\n")
    stub_bin = work / "Stub"
    subprocess.run(["clang", "-O0", "-o", str(stub_bin), str(stub_src)], check=True)
    swift_src = work / "capture.swift"
    swift_src.write_text(
        "import AppKit\n"
        "let appPath = CommandLine.arguments[1]\n"
        "let outPath = CommandLine.arguments[2]\n"
        "let icon = NSWorkspace.shared.icon(forFile: appPath)\n"
        "icon.size = NSSize(width: 1024, height: 1024)\n"
        "let rep = NSBitmapImageRep(\n"
        "    bitmapDataPlanes: nil,\n"
        "    pixelsWide: 2048, pixelsHigh: 2048,\n"
        "    bitsPerSample: 8, samplesPerPixel: 4,\n"
        "    hasAlpha: true, isPlanar: false,\n"
        "    colorSpaceName: .calibratedRGB,\n"
        "    bytesPerRow: 0, bitsPerPixel: 0\n"
        ")!\n"
        "rep.size = NSSize(width: 1024, height: 1024)\n"
        "NSGraphicsContext.saveGraphicsState()\n"
        "let ctx = NSGraphicsContext(bitmapImageRep: rep)!\n"
        "NSGraphicsContext.current = ctx\n"
        "ctx.imageInterpolation = .high\n"
        "NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {\n"
        "    icon.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024), from: .zero, operation: .sourceOver, fraction: 1.0)\n"
        "}\n"
        "NSGraphicsContext.restoreGraphicsState()\n"
        "let png = rep.representation(using: .png, properties: [:])!\n"
        "try png.write(to: URL(fileURLWithPath: outPath))\n"
    )
    cap_bin = work / "capture"
    subprocess.run(["swiftc", "-O", "-o", str(cap_bin), str(swift_src)], check=True)

    svg_src = work / "render_svg.swift"
    svg_src.write_text(
        "import AppKit\n"
        "import WebKit\n"
        "let app = NSApplication.shared\n"
        "app.setActivationPolicy(.prohibited)\n"
        "let svgPath = CommandLine.arguments[1]\n"
        "let outPath = CommandLine.arguments[2]\n"
        "let size = Int(CommandLine.arguments[3])!\n"
        "let svg = try! String(contentsOfFile: svgPath, encoding: .utf8)\n"
        "let html = \"<!doctype html><html><head><meta charset='utf-8'><style>html,body{margin:0;padding:0;width:\\(size)px;height:\\(size)px;background:transparent;overflow:hidden}svg{width:\\(size)px;height:\\(size)px;display:block}</style></head><body>\\(svg)</body></html>\"\n"
        "let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: size, height: size))\n"
        "wv.setValue(false, forKey: \"drawsBackground\")\n"
        "class D: NSObject, WKNavigationDelegate {\n"
        "  let size: Int; let outPath: String\n"
        "  init(_ s: Int, _ o: String) { self.size = s; self.outPath = o }\n"
        "  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {\n"
        "    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {\n"
        "      let cfg = WKSnapshotConfiguration()\n"
        "      cfg.rect = NSRect(x: 0, y: 0, width: self.size, height: self.size)\n"
        "      cfg.snapshotWidth = NSNumber(value: self.size)\n"
        "      webView.takeSnapshot(with: cfg) { img, _ in\n"
        "        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: self.size, pixelsHigh: self.size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!\n"
        "        rep.size = NSSize(width: self.size, height: self.size)\n"
        "        NSGraphicsContext.saveGraphicsState()\n"
        "        let ctx = NSGraphicsContext(bitmapImageRep: rep)!\n"
        "        ctx.imageInterpolation = .high\n"
        "        NSGraphicsContext.current = ctx\n"
        "        NSColor.clear.setFill()\n"
        "        NSRect(x: 0, y: 0, width: self.size, height: self.size).fill()\n"
        "        img!.draw(in: NSRect(x: 0, y: 0, width: self.size, height: self.size), from: .zero, operation: .sourceOver, fraction: 1.0)\n"
        "        NSGraphicsContext.restoreGraphicsState()\n"
        "        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: self.outPath))\n"
        "        exit(0)\n"
        "      }\n"
        "    }\n"
        "  }\n"
        "}\n"
        "let del = D(size, outPath)\n"
        "wv.navigationDelegate = del\n"
        "wv.loadHTMLString(html, baseURL: nil)\n"
        "RunLoop.main.run()\n"
    )
    svg_bin = work / "render_svg"
    subprocess.run(["swiftc", "-O", "-o", str(svg_bin), str(svg_src)], check=True)
    _TOOLS_CACHE = (stub_bin, cap_bin, svg_bin)
    return _TOOLS_CACHE


def render_svg_to_png(svg_text, out_path, size=1024):
    _, _, svg_bin = _capture_tools()
    with tempfile.NamedTemporaryFile("w", suffix=".svg", delete=False) as handle:
        handle.write(svg_text)
        tmp_svg = Path(handle.name)
    try:
        subprocess.run([str(svg_bin), str(tmp_svg), str(out_path), str(size)], check=True)
    finally:
        tmp_svg.unlink(missing_ok=True)


def sync_icon_composer_png_layers():
    mac_assets = MAC / "AppIcon.icon/Assets"
    ios_assets = IOS_ICON / "Assets"
    for svg_file in sorted(mac_assets.glob("*.svg")):
        png_file = mac_assets / f"{svg_file.stem}.png"
        render_svg_to_png(svg_file.read_text(), png_file, 1024)
        if ios_assets.exists():
            shutil.copyfile(png_file, ios_assets / png_file.name)

    pastel_mark_svg = (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024" fill="none">'
        '<defs>'
        '<filter id="p" x="-6%" y="-6%" width="112%" height="112%" color-interpolation-filters="sRGB">'
        '<feTurbulence type="fractalNoise" baseFrequency="0.05" numOctaves="2" seed="14" result="en"/>'
        '<feDisplacementMap in="SourceGraphic" in2="en" scale="11" xChannelSelector="R" yChannelSelector="G" result="rg"/>'
        '<feTurbulence type="fractalNoise" baseFrequency="0.88" numOctaves="4" seed="25" result="fg"/>'
        '<feColorMatrix type="saturate" values="0" in="fg" result="mg"/>'
        '<feComponentTransfer in="mg" result="sg"><feFuncR type="linear" slope="0.6" intercept="0.2"/><feFuncG type="linear" slope="0.56" intercept="0.2"/><feFuncB type="linear" slope="0.52" intercept="0.2"/><feFuncA type="linear" slope="0.24" intercept="0"/></feComponentTransfer>'
        '<feBlend mode="soft-light" in="sg" in2="rg" result="t1"/>'
        '<feComposite in="t1" in2="rg" operator="in"/>'
        '</filter>'
        '<linearGradient id="gs" x1="52%" y1="15%" x2="24%" y2="63%"><stop offset="0%" stop-color="#FCF3DF"/><stop offset="38%" stop-color="#EFC08D"/><stop offset="78%" stop-color="#CC7D5C"/><stop offset="100%" stop-color="#8B4842"/></linearGradient>'
        '<linearGradient id="gb" x1="18%" y1="62%" x2="54%" y2="80%"><stop offset="0%" stop-color="#9DC2B7"/><stop offset="55%" stop-color="#527B80"/><stop offset="100%" stop-color="#283F4B"/></linearGradient>'
        '<linearGradient id="gf" x1="86%" y1="62%" x2="28%" y2="82%"><stop offset="0%" stop-color="#699396"/><stop offset="48%" stop-color="#355364"/><stop offset="100%" stop-color="#1E2B38"/></linearGradient>'
        '</defs>'
        '<g filter="url(#p)">'
        f'<path d="{_mark_paths()["sun"]}" fill="url(#gs)"/>'
        f'<path d="{_mark_paths()["back"]}" fill="url(#gb)"/>'
        f'<path d="{_mark_paths()["front"]}" fill="url(#gf)"/>'
        '</g></svg>\n'
    )
    render_svg_to_png(pastel_mark_svg, SOURCE / "mark.png", 1024)
    Image.open(SOURCE / "mark.png").resize((128, 128), LZ).save(SOURCE / "mark-small.png")


def capture_mac_icon(icon_dir):
    icon_dir = Path(icon_dir).resolve()
    stub_bin, cap_bin, _ = _capture_tools()
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        tag = uuid.uuid4().hex[:10]
        app = root / f"ArkoCap-{tag}.app"
        macos = app / "Contents/MacOS"
        res = app / "Contents/Resources"
        macos.mkdir(parents=True)
        res.mkdir(parents=True)
        shutil.copy2(stub_bin, macos / "Stub")
        subprocess.run(
            [
                "xcrun", "actool",
                "--compile", str(res),
                "--app-icon", icon_dir.stem,
                "--platform", "macosx",
                "--minimum-deployment-target", "26.0",
                "--output-partial-info-plist", str(root / "partial.plist"),
                str(icon_dir),
            ],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        plist = {
            "CFBundleExecutable": "Stub",
            "CFBundleIdentifier": f"dev.arko.iconcap.{tag}",
            "CFBundleIconName": icon_dir.stem,
            "CFBundleIconFile": icon_dir.stem,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
        }
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps(plist))
        subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True, stderr=subprocess.DEVNULL)
        ns_path = root / "mac-2048.png"
        subprocess.run([str(cap_bin), str(app), str(ns_path)], check=True)
        ic_mask_path = root / "ic-mac.png"
        subprocess.run(
            [
                ICTOOL, str(icon_dir),
                "--export-image", "--output-file", str(ic_mask_path),
                "--platform", "macOS", "--rendition", "Default",
                "--width", "1024", "--height", "1024", "--scale", "1",
                "--design-generation", "27",
            ],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        raw = Image.open(ns_path).convert("RGBA")
        solid_box = raw.getchannel("A").point(lambda v: 255 if v >= 240 else 0).getbbox()
        tile = raw.crop(solid_box).resize((1024, 1024), LZ)
        tile.putalpha(Image.open(ic_mask_path).convert("RGBA").getchannel("A"))
        return raw.copy(), tile.copy()


def gradient(colors, height=1024):
    top, bottom = colors.split()
    ramp = Image.linear_gradient("L").resize((1, height))
    return ImageOps.colorize(ramp, "#" + top, "#" + bottom).resize((1024, height))


def layer(part, colors):
    mask = Image.open(MAC / f"AppIcon.icon/Assets/{part}-light.png").getchannel("A")
    _, y, _, end = mask.getbbox()
    fill = gradient(colors, end - y)
    image = Image.new("RGBA", mask.size)
    image.paste(fill, (0, y))
    image.putalpha(mask)
    return image


def glass(name, plate, colors):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        if name == "default":
            icon = MAC / "AppIcon.icon"
        else:
            icon = root / "Arko.icon"
            shutil.copytree(MAC / "AppIcon.icon", icon)
            config = icon / "icon.json"
            doc = json.loads(config.read_text())
            doc["fill-specializations"][0]["value"]["linear-gradient"] = [
                "srgb:" + ",".join(f"{v / 255:.5f}" for v in ImageColor.getrgb("#" + color)) + ",1.00000"
                for color in plate.split()
            ]
            config.write_text(json.dumps(doc))
            for part, color in zip(PARTS, colors):
                (icon / f"Assets/{part}-light.svg").write_text(_vector_layer_svg(part, color))
        mac_raw, mac_tile = capture_mac_icon(icon)
        ios_path = root / "ios-tile.png"
        subprocess.run(
            [
                ICTOOL, str(icon),
                "--export-image", "--output-file", str(ios_path),
                "--platform", "iOS", "--rendition", "Default",
                "--width", "1024", "--height", "1024", "--scale", "1",
                "--design-generation", "27",
            ],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        ios_tile = Image.open(ios_path).convert("RGBA").copy()
        return mac_raw, mac_tile, ios_tile


def write_painted_flat(name, palette, mac_mask):
    plate, back_c, front_c, sun_c = palette
    p_top, p_bot = plate.split()
    b_top, b_bot = back_c.split()
    f_top, f_bot = front_c.split()
    s_top, s_bot = sun_c.split()
    flat_svg = (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024" fill="none">'
        '<defs>'
        '<filter id="pf" x="-4%" y="-4%" width="108%" height="108%" color-interpolation-filters="sRGB">'
        '<feTurbulence type="fractalNoise" baseFrequency="0.85" numOctaves="3" seed="19" result="fg"/>'
        '<feColorMatrix type="saturate" values="0" in="fg" result="mg"/>'
        '<feComponentTransfer in="mg" result="sg"><feFuncR type="linear" slope="0.58" intercept="0.21"/><feFuncG type="linear" slope="0.55" intercept="0.21"/><feFuncB type="linear" slope="0.52" intercept="0.21"/><feFuncA type="linear" slope="0.22" intercept="0"/></feComponentTransfer>'
        '<feBlend mode="soft-light" in="sg" in2="SourceGraphic" result="t1"/>'
        '<feComposite in="t1" in2="SourceAlpha" operator="in"/>'
        '</filter>'
        f'<linearGradient id="gp" x1="0%" y1="0%" x2="0%" y2="100%"><stop offset="0%" stop-color="#{p_top}"/><stop offset="100%" stop-color="#{p_bot}"/></linearGradient>'
        f'<linearGradient id="gs" x1="52%" y1="15%" x2="24%" y2="63%"><stop offset="0%" stop-color="#{s_top}"/><stop offset="100%" stop-color="#{s_bot}"/></linearGradient>'
        f'<linearGradient id="gb" x1="18%" y1="62%" x2="54%" y2="80%"><stop offset="0%" stop-color="#{b_top}"/><stop offset="100%" stop-color="#{b_bot}"/></linearGradient>'
        f'<linearGradient id="gf" x1="86%" y1="62%" x2="28%" y2="82%"><stop offset="0%" stop-color="#{f_top}"/><stop offset="100%" stop-color="#{f_bot}"/></linearGradient>'
        '</defs>'
        '<rect width="1024" height="1024" fill="url(#gp)"/>'
        '<g filter="url(#pf)">'
        f'<path d="{_mark_paths()["sun"]}" fill="url(#gs)"/>'
        f'<path d="{_mark_paths()["back"]}" fill="url(#gb)"/>'
        f'<path d="{_mark_paths()["front"]}" fill="url(#gf)"/>'
        '</g></svg>\n'
    )
    with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as handle:
        tmp_png = Path(handle.name)
    try:
        render_svg_to_png(flat_svg, tmp_png, 1024)
        square = Image.open(tmp_png).convert("RGB")
    finally:
        tmp_png.unlink(missing_ok=True)
    flat_id = f"{name}-flat"
    preview = square.resize((240, 240), LZ)
    square.save(IOS / f"AppIcon-{flat_id}.appiconset/icon.png")
    preview.save(IOS / f"AppIconPreview-{flat_id}.imageset/AppIconPreview-{flat_id}.png")
    mac_tile = square.convert("RGBA")
    mac_tile.putalpha(mac_mask)
    canvas = Image.new("RGBA", (512, 512))
    face = mac_tile.resize((412, 412), LZ)
    shadow = Image.new("RGBA", (512, 512), (0, 0, 0, 0))
    sh_alpha = face.getchannel("A").point(lambda a: int(a * 0.28))
    sh_layer = Image.new("RGBA", (412, 412), (0, 0, 0, 255))
    sh_layer.putalpha(sh_alpha)
    shadow.paste(sh_layer, (50, 53))
    shadow = shadow.filter(ImageFilter.GaussianBlur(7))
    canvas.alpha_composite(shadow)
    canvas.alpha_composite(face, (50, 50))
    canvas.save(MAC / f"app-icons/{flat_id}.png")


def silhouette(parts):
    back, front, sun = [image.getchannel("A") for image in parts]
    seam = front.filter(ImageFilter.MaxFilter(57))
    glyph = Image.new("RGBA", back.size, (255, 255, 255, 0))
    glyph.putalpha(ImageChops.lighter(ImageChops.subtract(back, seam), ImageChops.lighter(front, sun)))
    return glyph


def adaptive_layer(foreground):
    image = Image.new("RGBA", (432, 432))
    image.paste(foreground.resize((260, 260), LZ), (86, 86))
    return image


def android(name, plate, foreground):
    resource = name.replace("-", "_")
    bitmaps = RES / "drawable-xxxhdpi"
    filename = "ic_launcher_foreground" if name == "default" else f"ic_launcher_{resource}_foreground"
    adaptive_layer(foreground).save(bitmaps / f"{filename}.webp", lossless=True, method=6)
    if name == "default":
        return
    top, bottom = plate.split()
    (RES / f"drawable/ic_launcher_{resource}_background.xml").write_text(
        f'<vector xmlns:android="http://schemas.android.com/apk/res/android" xmlns:aapt="http://schemas.android.com/aapt" android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">\n'
        f'    <path android:pathData="M0,0 H108 V108 H0 Z">\n'
        f'        <aapt:attr name="android:fillColor"><gradient android:type="linear" android:startX="0" android:startY="18" android:endX="0" android:endY="90" android:startColor="#FF{top}" android:endColor="#FF{bottom}" /></aapt:attr>\n'
        f'    </path>\n'
        f'</vector>\n'
    )


def write_choice(name, palette):
    plate, *colors = palette
    parts = [layer(part, color) for part, color in zip(PARTS, colors)]
    foreground = Image.new("RGBA", (1024, 1024))
    for part in parts:
        foreground.alpha_composite(part)
    square = gradient(plate)
    mac_raw, mac_tile, ios_tile = glass(name, plate, colors)
    if name == "default":
        mac_tile.save(SOURCE / "app-icon.png")
    mac_512 = mac_raw.resize((512, 512), LZ)
    square.paste(ios_tile, mask=ios_tile)
    mask = foreground.getchannel("A")
    foreground = square.convert("RGBA")
    foreground.putalpha(mask)
    android(name, plate, foreground)
    preview = square.resize((240, 240), LZ)
    write_painted_flat(name, palette, mac_tile.getchannel("A"))
    if name == "default":
        picture = square.resize((360, 360), LZ)
        if (IOS / "AppIconPreview.imageset").exists():
            picture.save(IOS / "AppIconPreview.imageset/AppIconPreview.png")
        if (IOS / "AppIconPreview-default.imageset").exists():
            preview.save(IOS / "AppIconPreview-default.imageset/AppIconPreview-default.png")
        if (IOS / "StartAppIcon.imageset").exists():
            mac_tile.resize((256, 256), LZ).save(IOS / "StartAppIcon.imageset/StartAppIcon.png")
        if IOS_ONBOARDING_PREVIEW.parent.exists():
            picture.save(IOS_ONBOARDING_PREVIEW)
        return
    mac_512.save(MAC / f"app-icons/{name}.png")
    square.save(IOS / f"AppIcon-{name}.appiconset/icon.png")
    preview.save(IOS / f"AppIconPreview-{name}.imageset/AppIconPreview-{name}.png")


def report(name):
    path = MAC / ("AppIcon.appiconset/icon_512x512_1x.png" if name == "default" else f"app-icons/{name}.png")
    preview_dir = IOS / ("AppIconPreview-default.imageset/AppIconPreview-default.png" if name == "default" else f"AppIconPreview-{name}.imageset/AppIconPreview-{name}.png")
    if not path.exists() or not preview_dir.exists():
        return
    tile = Image.open(path).convert("RGB").crop((50, 50, 462, 462)).resize((240, 240), LZ)
    preview = Image.open(preview_dir).convert("RGB")
    diff = ImageChops.difference(tile, preview).crop((24, 24, 216, 216))
    print(f"{name:14s} maximum channel RMS {max(ImageStat.Stat(diff).rms):.2f} / 255")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--report", action="store_true")
    args = parser.parse_args()
    if not args.report:
        sync_icon_composer_png_layers()
    for name, palette in PALETTES.items():
        if not args.report:
            write_choice(name, palette)
        report(name)
    for name in PALETTES:
        report(f"{name}-flat")

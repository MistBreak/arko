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


CURATED_STYLES = {
    "coastal": {
        "plate": ("231F26", "18161C", "101015"),
        "glow": ("F5B37E", 0.30, "50%", "70%"),
        "main": ("FFF8E8", "F4C68E", "D57D58", "9F4E42"),
        "jib": ("FCEAD2", "E6A876", "B9654B", "863E38"),
        "back": ("B0E2D5", "5F9397", "2A4654"),
        "front": ("79ACAE", "3B6174", "1B2D3C"),
        "stroke": None,
        "rim": ("FFFFFF", 0.24),
        "outer": 0.0,
        "shadow": 0.26,
        "grain": 0.0,
    },
    "impasto": {
        "plate": ("2E2020", "1F1618", "140E11"),
        "glow": ("FFBE73", 0.38, "52%", "64%"),
        "main": ("FFF9E6", "F8BE74", "D96843", "96392F"),
        "jib": ("FDE6C4", "EA9B5C", "BC5238", "7D2D29"),
        "back": ("A8D5C5", "548384", "26404A"),
        "front": ("6FA09E", "335867", "192935"),
        "stroke": None,
        "rim": ("FFEBD0", 0.25),
        "outer": 0.0,
        "shadow": 0.28,
        "grain": 0.26,
    },
    "sea-glass": {
        "plate": ("182638", "0F1926", "091019"),
        "glow": ("7CC8FF", 0.32, "50%", "66%"),
        "main": ("FFFFFF", "FFE3C2", "E59A73", "A95D4D"),
        "jib": ("F7EFE6", "E5BE9E", "B67662", "7E4944"),
        "back": ("C8F2EE", "6AB0BE", "2B5B73"),
        "front": ("8CD0E3", "3A7999", "183B56"),
        "stroke": ("FFFFFF", 4.0, 0.48),
        "rim": ("FFFFFF", 0.44),
        "outer": 0.0,
        "shadow": 0.26,
        "grain": 0.0,
    },
    "woodblock": {
        "plate": ("F3EAD8", "E8DAC2", "DBC7A8"),
        "glow": ("F59D62", 0.28, "54%", "62%"),
        "main": ("FFFDF7", "F3B382", "D95F3E", "A63826"),
        "jib": ("FBEAD7", "E28B5B", "B8432B", "88291D"),
        "back": ("8FB6BE", "497587", "234457"),
        "front": ("548094", "234B63", "12293A"),
        "stroke": ("2A211B", 3.5, 0.22),
        "rim": ("785634", 0.24),
        "outer": 0.12,
        "shadow": 0.18,
        "grain": 0.18,
    },
    "nordic": {
        "plate": ("F2F6F8", "E1EBF0", "CDDCE4"),
        "glow": ("FFE6C2", 0.46, "50%", "60%"),
        "main": ("FFFFFF", "F8E3C8", "DF9F74", "B56F52"),
        "jib": ("FBF5EE", "E8C6A5", "C28362", "945946"),
        "back": ("B5D8D6", "74A4AA", "446D78"),
        "front": ("82B0BA", "467285", "274557"),
        "stroke": ("FFFFFF", 3.0, 0.50),
        "rim": ("FFFFFF", 0.75),
        "outer": 0.10,
        "shadow": 0.16,
        "grain": 0.0,
    },
    "azure": {
        "plate": ("A7D7F5", "DCF0FA", "F7F0E2"),
        "glow": ("FFFDF5", 0.78, "52%", "64%"),
        "main": ("FFFFFF", "FFE3B3", "E9965C", "B65B39"),
        "jib": ("FFF8EC", "F1C08A", "C8754B", "93462F"),
        "back": ("7CE3DC", "2E9BAB", "165A70"),
        "front": ("3CA3C7", "1A5F8C", "0E3659"),
        "stroke": ("FFFFFF", 3.5, 0.65),
        "rim": ("FFFFFF", 0.85),
        "outer": 0.14,
        "shadow": 0.16,
        "grain": 0.0,
    },
    "rose-dawn": {
        "plate": ("EEC5C0", "FBE8E0", "ECD0C2"),
        "glow": ("FFFDF6", 0.75, "50%", "62%"),
        "main": ("FFFFFF", "FFCEA3", "E07454", "A63F37"),
        "jib": ("FFF3E6", "EFA37A", "C05744", "8A312E"),
        "back": ("8AD0C7", "458890", "214A58"),
        "front": ("5A9BA7", "295A72", "153244"),
        "stroke": ("FFFFFF", 3.5, 0.55),
        "rim": ("FFFFFF", 0.82),
        "outer": 0.14,
        "shadow": 0.16,
        "grain": 0.0,
    },
    "celadon": {
        "plate": ("B8DDD2", "E4F3EE", "CCE3DB"),
        "glow": ("FFFCF2", 0.74, "50%", "62%"),
        "main": ("FFFDF8", "F9C28B", "DA704C", "9D3E2E"),
        "jib": ("FDF1E1", "E79C68", "B9553A", "802F25"),
        "back": ("75C1B0", "367C74", "194645"),
        "front": ("498E8D", "20545D", "102F39"),
        "stroke": ("FFFFFF", 3.5, 0.55),
        "rim": ("FFFFFF", 0.82),
        "outer": 0.14,
        "shadow": 0.16,
        "grain": 0.0,
    },
    "pearl": {
        "plate": ("F8FAFD", "EDF2F8", "DAE3F0"),
        "glow": ("FFFFFF", 0.90, "48%", "40%"),
        "main": ("94D0FF", "3E87E8", "1D56B8", "13377F"),
        "jib": ("B4E0FF", "5A9CF2", "2A66C4", "19428E"),
        "back": ("8AD7DC", "3F8EA3", "1D5068"),
        "front": ("4D9DC2", "205A83", "0F314E"),
        "stroke": ("FFFFFF", 3.5, 0.50),
        "rim": ("FFFFFF", 0.94),
        "outer": 0.14,
        "shadow": 0.15,
        "grain": 0.0,
    },
    "honey": {
        "plate": ("EED7B9", "FFF8EC", "EAD1B0"),
        "glow": ("FFFFFF", 0.80, "50%", "58%"),
        "main": ("FFE2B0", "F69756", "CF5036", "8F2C24"),
        "jib": ("FCD097", "E27945", "B23D2B", "78211C"),
        "back": ("80C6BD", "3D8184", "1D4953"),
        "front": ("50909D", "26566A", "143141"),
        "stroke": ("FFFFFF", 3.5, 0.50),
        "rim": ("FFFFFF", 0.84),
        "outer": 0.15,
        "shadow": 0.16,
        "grain": 0.0,
    },
}

SQUIRCLE = "M 395.4 0 L 628.6 0 C 695.1 0 769.5 0 821.3 10.6 C 916.4 28.3 995.7 107.6 1013.4 202.7 C 1024 254.5 1024 328.9 1024 395.4 L 1024 628.6 C 1024 695.1 1024 769.5 1013.4 821.3 C 995.7 916.4 916.4 995.7 821.3 1013.4 C 769.5 1024 695.1 1024 628.6 1024 L 395.4 1024 C 328.9 1024 254.5 1024 202.7 1013.4 C 107.6 995.7 28.3 916.4 10.6 821.3 C 0 769.5 0 695.1 0 628.6 L 0 395.4 C 0 328.9 0 254.5 10.6 202.7 C 28.3 107.6 107.6 28.3 202.7 10.6 C 254.5 0 328.9 0 395.4 0 Z"


def write_curated_mac_icons():
    paths = _mark_paths()
    sail_parts = [segment.strip() + "Z" for segment in paths["sun"].split("Z") if segment.strip()]
    main_sail, jib_sail = sail_parts[0], sail_parts[1]
    mask_svg = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024"><path d="{SQUIRCLE}" fill="#FFFFFF"/></svg>\n'
    with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as handle:
        mask_png = Path(handle.name)
    try:
        render_svg_to_png(mask_svg, mask_png, 1024)
        mac_mask = Image.open(mask_png).convert("RGBA").getchannel("A")
    finally:
        mask_png.unlink(missing_ok=True)

    for name, spec in CURATED_STYLES.items():
        p0, p1, p2 = spec["plate"]
        gc, gop, gcx, gcy = spec["glow"]
        m0, m1, m2, m3 = spec["main"]
        j0, j1, j2, j3 = spec["jib"]
        b0, b1, b2 = spec["back"]
        f0, f1, f2 = spec["front"]
        rc, rop = spec["rim"]
        stroke = ""
        if spec["stroke"] is not None:
            sc, sw, sop = spec["stroke"]
            stroke = f' stroke="#{sc}" stroke-width="{sw}" stroke-opacity="{sop}"'
        grain_def = ""
        grain_open = "<g>"
        if spec["grain"] > 0:
            grain_def = (
                '<filter id="gr" x="-4%" y="-4%" width="108%" height="108%" color-interpolation-filters="sRGB">'
                '<feTurbulence type="fractalNoise" baseFrequency="0.78" numOctaves="3" seed="17" result="n"/>'
                '<feColorMatrix type="saturate" values="0" in="n" result="m"/>'
                f'<feComponentTransfer in="m" result="g"><feFuncR type="linear" slope="0.55" intercept="0.22"/><feFuncG type="linear" slope="0.53" intercept="0.22"/><feFuncB type="linear" slope="0.50" intercept="0.22"/><feFuncA type="linear" slope="{spec["grain"]}" intercept="0"/></feComponentTransfer>'
                '<feBlend mode="soft-light" in="g" in2="SourceGraphic" result="b"/>'
                '<feComposite in="b" in2="SourceAlpha" operator="in"/>'
                '</filter>'
            )
            grain_open = '<g filter="url(#gr)">'
        outer = ""
        if spec["outer"] > 0:
            outer = f'<path d="{SQUIRCLE}" stroke="#0F172A" stroke-opacity="{spec["outer"]}" stroke-width="4" fill="none"/>'
        tile_svg = (
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024" fill="none">'
            '<defs>'
            f'<linearGradient id="gp" x1="512" y1="0" x2="512" y2="1024" gradientUnits="userSpaceOnUse"><stop offset="0%" stop-color="#{p0}"/><stop offset="56%" stop-color="#{p1}"/><stop offset="100%" stop-color="#{p2}"/></linearGradient>'
            f'<radialGradient id="gg" cx="{gcx}" cy="{gcy}" r="58%"><stop offset="0%" stop-color="#{gc}" stop-opacity="{gop}"/><stop offset="100%" stop-color="#{p1}" stop-opacity="0"/></radialGradient>'
            f'<linearGradient id="gm" x1="560" y1="156" x2="420" y2="628" gradientUnits="userSpaceOnUse"><stop offset="0%" stop-color="#{m0}"/><stop offset="38%" stop-color="#{m1}"/><stop offset="76%" stop-color="#{m2}"/><stop offset="100%" stop-color="#{m3}"/></linearGradient>'
            f'<linearGradient id="gj" x1="376" y1="284" x2="208" y2="628" gradientUnits="userSpaceOnUse"><stop offset="0%" stop-color="#{j0}"/><stop offset="42%" stop-color="#{j1}"/><stop offset="80%" stop-color="#{j2}"/><stop offset="100%" stop-color="#{j3}"/></linearGradient>'
            f'<linearGradient id="gb" x1="210" y1="646" x2="520" y2="804" gradientUnits="userSpaceOnUse"><stop offset="0%" stop-color="#{b0}"/><stop offset="54%" stop-color="#{b1}"/><stop offset="100%" stop-color="#{b2}"/></linearGradient>'
            f'<linearGradient id="gf" x1="820" y1="636" x2="280" y2="804" gradientUnits="userSpaceOnUse"><stop offset="0%" stop-color="#{f0}"/><stop offset="50%" stop-color="#{f1}"/><stop offset="100%" stop-color="#{f2}"/></linearGradient>'
            f'<filter id="sh" x="-14%" y="-14%" width="128%" height="132%"><feDropShadow dx="0" dy="11" stdDeviation="13" flood-color="#0B1522" flood-opacity="{spec["shadow"]}"/></filter>'
            f'{grain_def}</defs>'
            '<rect width="1024" height="1024" fill="url(#gp)"/>'
            '<rect width="1024" height="1024" fill="url(#gg)"/>'
            f'<g filter="url(#sh)">{grain_open}'
            f'<path d="{jib_sail}" fill="url(#gj)"{stroke}/>'
            f'<path d="{main_sail}" fill="url(#gm)"{stroke}/>'
            f'<path d="{paths["back"]}" fill="url(#gb)"/>'
            f'<path d="{paths["front"]}" fill="url(#gf)"/>'
            f'</g></g><path d="{SQUIRCLE}" stroke="#{rc}" stroke-opacity="{rop}" stroke-width="12" fill="none"/>{outer}</svg>\n'
        )
        with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as handle:
            tmp_png = Path(handle.name)
        try:
            render_svg_to_png(tile_svg, tmp_png, 1024)
            mac_tile = Image.open(tmp_png).convert("RGBA")
        finally:
            tmp_png.unlink(missing_ok=True)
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
        canvas.save(MAC / f"app-icons/{name}.png")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--report", action="store_true")
    parser.add_argument("--curated-only", action="store_true")
    args = parser.parse_args()
    if args.curated_only:
        write_curated_mac_icons()
        raise SystemExit(0)
    if not args.report:
        sync_icon_composer_png_layers()
        write_curated_mac_icons()
    for name, palette in PALETTES.items():
        if not args.report:
            write_choice(name, palette)
        report(name)
    for name in PALETTES:
        report(f"{name}-flat")

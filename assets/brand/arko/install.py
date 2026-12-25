import base64
import json
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

from PIL import Image

from phone_app_icons import MAC, ROOT, SOURCE, _mark_paths, render_svg_to_png

OUT = ROOT / "output/brand/arko/final"
UI = ROOT / "crates/arko-ui/assets"
ENGINE = ROOT / "engine/chromium/src"
LZ = Image.Resampling.LANCZOS


def desktop():
    tile = Image.open(SOURCE / "app-icon.png").convert("RGBA")
    catalog = MAC / "AppIcon.appiconset"
    for entry in json.loads((catalog / "Contents.json").read_text())["images"]:
        size = int(entry["size"].split("x")[0]) * int(entry["scale"][0])
        shutil.copyfile(OUT / f"icon-{size}.png", catalog / entry["filename"])
    for target in (UI / "ntp-mark").glob("*.png"):
        profile, part = target.stem.split("-")
        prefix = "ntp-mark" if profile == "green" else f"ntp-mark-{profile}"
        shutil.copyfile(OUT / f"{prefix}-{part}@2x.png", target)
    shutil.copyfile(OUT / "new-tab-mark@2x.png", UI / "new-tab-mark.png")
    tile_512 = tile.resize((512, 512), LZ)
    for dest in (
        UI / "app-icon.png",
        UI / "onboarding/app-icon.png",
        ROOT / "apps/browser/assets/app-icon.png",
        ROOT / "extras/raycast-arko/assets/icon.png",
    ):
        tile_512.save(dest)
    for action in (
        ROOT / "apps/phone/ios/Action/Assets.xcassets/AppIcon.appiconset/OpenInArko.png",
        ROOT / "apps/iphone/Extensions/Action/Assets.xcassets/AppIcon.appiconset/OpenInArko.png",
    ):
        if action.parent.exists():
            mask = Image.open(OUT / "new-tab-mark-512.png").resize((606, 606), LZ)
            image = Image.new("RGBA", (1024, 1024))
            image.paste(mask, (209, 209))
            image.save(action)


def paint_layers():
    paths = _mark_paths()
    sail_parts = [segment.strip() + "Z" for segment in paths["sun"].split("Z") if segment.strip()]
    main_sail, jib_sail = sail_parts[0], sail_parts[1]
    defs = (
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
        '<linearGradient id="gm" x1="560" y1="156" x2="420" y2="628" gradientUnits="userSpaceOnUse"><stop offset="0%" stop-color="#FFF8E8"/><stop offset="38%" stop-color="#F4C68E"/><stop offset="76%" stop-color="#D57D58"/><stop offset="100%" stop-color="#9F4E42"/></linearGradient>'
        '<linearGradient id="gj" x1="376" y1="284" x2="208" y2="628" gradientUnits="userSpaceOnUse"><stop offset="0%" stop-color="#FCEAD2"/><stop offset="42%" stop-color="#E6A876"/><stop offset="80%" stop-color="#B9654B"/><stop offset="100%" stop-color="#863E38"/></linearGradient>'
        '<linearGradient id="gb" x1="210" y1="646" x2="520" y2="804" gradientUnits="userSpaceOnUse"><stop offset="0%" stop-color="#B0E2D5"/><stop offset="54%" stop-color="#5F9397"/><stop offset="100%" stop-color="#2A4654"/></linearGradient>'
        '<linearGradient id="gf" x1="820" y1="636" x2="280" y2="804" gradientUnits="userSpaceOnUse"><stop offset="0%" stop-color="#79ACAE"/><stop offset="50%" stop-color="#3B6174"/><stop offset="100%" stop-color="#1B2D3C"/></linearGradient>'
        '</defs>'
    )
    box = (132, 144, 892, 816)
    size = (822, 727)
    paint_dir = ROOT / "apps/site/src/assets/paint"
    layers = {
        "sun.png": f'<path d="{jib_sail}" fill="url(#gj)"/><path d="{main_sail}" fill="url(#gm)"/>',
        "hills.png": f'<path d="{paths["back"]}" fill="url(#gb)"/><path d="{paths["front"]}" fill="url(#gf)"/>',
        "sail-main.png": f'<path d="{main_sail}" fill="url(#gm)"/>',
        "sail-jib.png": f'<path d="{jib_sail}" fill="url(#gj)"/>',
        "wave-back.png": f'<path d="{paths["back"]}" fill="url(#gb)"/>',
        "wave-front.png": f'<path d="{paths["front"]}" fill="url(#gf)"/>',
    }
    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        for filename, body in layers.items():
            svg = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024" fill="none">{defs}<g filter="url(#p)">{body}</g></svg>\n'
            raw_path = tmp_dir / filename
            render_svg_to_png(svg, raw_path, 1024)
            Image.open(raw_path).convert("RGBA").crop(box).resize(size, LZ).save(paint_dir / filename)


def og_card():
    paths = _mark_paths()
    sail_parts = [segment.strip() + "Z" for segment in paths["sun"].split("Z") if segment.strip()]
    main_sail, jib_sail = sail_parts[0], sail_parts[1]
    font_b64 = base64.b64encode((ROOT / "apps/site/src/assets/fonts/allo-core.woff2").read_bytes()).decode()
    icon_b64 = base64.b64encode((ROOT / "apps/site/src/assets/app-icon.png").read_bytes()).decode()
    og_svg = (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1200 1200" width="1200" height="1200">'
        '<defs>'
        '<style>'
        f'@font-face {{ font-family: "AlloOG"; src: url("data:font/woff2;base64,{font_b64}") format("woff2"); font-weight: 100 900; }}'
        '.headline { font-family: "AlloOG", -apple-system, sans-serif; font-weight: 760; font-size: 118px; fill: #121A24; letter-spacing: -3.8px; }'
        '.brand { font-family: "AlloOG", -apple-system, sans-serif; font-weight: 740; font-size: 46px; fill: #121A24; letter-spacing: -1.4px; }'
        '</style>'
        '<linearGradient id="sky" x1="0%" y1="0%" x2="100%" y2="100%">'
        '<stop offset="0%" stop-color="#F6F0E6"/>'
        '<stop offset="54%" stop-color="#EFE0CA"/>'
        '<stop offset="100%" stop-color="#DFBE9B"/>'
        '</linearGradient>'
        '<radialGradient id="glow" cx="75%" cy="54%" r="44%">'
        '<stop offset="0%" stop-color="#FFF8E6" stop-opacity="0.94"/>'
        '<stop offset="46%" stop-color="#F4C78F" stop-opacity="0.48"/>'
        '<stop offset="100%" stop-color="#DFBE9B" stop-opacity="0"/>'
        '</radialGradient>'
        '<linearGradient id="sea-far" x1="0%" y1="0%" x2="100%" y2="100%">'
        '<stop offset="0%" stop-color="#BBE0D6" stop-opacity="0.52"/>'
        '<stop offset="100%" stop-color="#699498" stop-opacity="0.62"/>'
        '</linearGradient>'
        '<linearGradient id="sea-mid" x1="100%" y1="0%" x2="0%" y2="100%">'
        '<stop offset="0%" stop-color="#7BA7A7" stop-opacity="0.82"/>'
        '<stop offset="100%" stop-color="#355668" stop-opacity="0.90"/>'
        '</linearGradient>'
        '<linearGradient id="sea-near" x1="0%" y1="0%" x2="100%" y2="100%">'
        '<stop offset="0%" stop-color="#436A7B" stop-opacity="0.88"/>'
        '<stop offset="100%" stop-color="#1E3140" stop-opacity="0.94"/>'
        '</linearGradient>'
        '<linearGradient id="gm" x1="560" y1="156" x2="420" y2="628" gradientUnits="userSpaceOnUse">'
        '<stop offset="0%" stop-color="#FFF8E8"/>'
        '<stop offset="38%" stop-color="#F4C68E"/>'
        '<stop offset="76%" stop-color="#D57D58"/>'
        '<stop offset="100%" stop-color="#9F4E42"/>'
        '</linearGradient>'
        '<linearGradient id="gj" x1="376" y1="284" x2="208" y2="628" gradientUnits="userSpaceOnUse">'
        '<stop offset="0%" stop-color="#FCEAD2"/>'
        '<stop offset="42%" stop-color="#E6A876"/>'
        '<stop offset="80%" stop-color="#B9654B"/>'
        '<stop offset="100%" stop-color="#863E38"/>'
        '</linearGradient>'
        '<linearGradient id="gb" x1="210" y1="646" x2="520" y2="804" gradientUnits="userSpaceOnUse">'
        '<stop offset="0%" stop-color="#B0E2D5"/>'
        '<stop offset="54%" stop-color="#5F9397"/>'
        '<stop offset="100%" stop-color="#2A4654"/>'
        '</linearGradient>'
        '<linearGradient id="gf" x1="820" y1="636" x2="280" y2="804" gradientUnits="userSpaceOnUse">'
        '<stop offset="0%" stop-color="#79ACAE"/>'
        '<stop offset="50%" stop-color="#3B6174"/>'
        '<stop offset="100%" stop-color="#1B2D3C"/>'
        '</linearGradient>'
        '<filter id="pastel" x="-8%" y="-8%" width="116%" height="116%" color-interpolation-filters="sRGB">'
        '<feTurbulence type="fractalNoise" baseFrequency="0.045" numOctaves="2" seed="14" result="en"/>'
        '<feDisplacementMap in="SourceGraphic" in2="en" scale="9" xChannelSelector="R" yChannelSelector="G" result="rg"/>'
        '<feTurbulence type="fractalNoise" baseFrequency="0.85" numOctaves="4" seed="25" result="fg"/>'
        '<feColorMatrix type="saturate" values="0" in="fg" result="mg"/>'
        '<feComponentTransfer in="mg" result="sg"><feFuncR type="linear" slope="0.58" intercept="0.2"/><feFuncG type="linear" slope="0.55" intercept="0.2"/><feFuncB type="linear" slope="0.52" intercept="0.2"/><feFuncA type="linear" slope="0.22" intercept="0"/></feComponentTransfer>'
        '<feBlend mode="soft-light" in="sg" in2="rg" result="t1"/>'
        '<feComposite in="t1" in2="rg" operator="in"/>'
        '</filter>'
        '<filter id="canvas" x="0%" y="0%" width="100%" height="100%" color-interpolation-filters="sRGB">'
        '<feTurbulence type="fractalNoise" baseFrequency="0.65" numOctaves="3" seed="7" result="n"/>'
        '<feColorMatrix type="saturate" values="0" in="n" result="m"/>'
        '<feComponentTransfer in="m" result="g"><feFuncR type="linear" slope="0.4" intercept="0.3"/><feFuncG type="linear" slope="0.4" intercept="0.3"/><feFuncB type="linear" slope="0.4" intercept="0.3"/><feFuncA type="linear" slope="0.075" intercept="0"/></feComponentTransfer>'
        '<feBlend mode="soft-light" in="g" in2="SourceGraphic"/>'
        '</filter>'
        '<clipPath id="card"><rect width="1200" height="630"/></clipPath>'
        '</defs>'
        '<g clip-path="url(#card)">'
        '<g filter="url(#canvas)">'
        '<rect width="1200" height="630" fill="url(#sky)"/>'
        '<rect width="1200" height="630" fill="url(#glow)"/>'
        '<path d="M-40 488 C220 458 470 512 730 476 C930 448 1085 468 1240 494 L1240 660 L-40 660 Z" fill="url(#sea-far)" filter="url(#pastel)"/>'
        '</g>'
        '<g transform="translate(592 78) scale(0.56)" filter="url(#pastel)">'
        f'<path d="{jib_sail}" fill="url(#gj)"/>'
        f'<path d="{main_sail}" fill="url(#gm)"/>'
        f'<path d="{paths["back"]}" fill="url(#gb)"/>'
        f'<path d="{paths["front"]}" fill="url(#gf)"/>'
        '</g>'
        '<g filter="url(#canvas)">'
        '<path d="M-40 518 C260 546 540 492 820 502 C980 508 1110 498 1240 492 L1240 660 L-40 660 Z" fill="url(#sea-mid)" filter="url(#pastel)"/>'
        '<ellipse cx="884" cy="548" rx="190" ry="13" fill="#F6CA92" fill-opacity="0.28" filter="url(#pastel)"/>'
        '<ellipse cx="876" cy="572" rx="138" ry="7" fill="#FFF8E6" fill-opacity="0.24" filter="url(#pastel)"/>'
        '<path d="M-40 568 C300 540 630 588 940 558 C1080 544 1170 554 1240 564 L1240 660 L-40 660 Z" fill="url(#sea-near)" filter="url(#pastel)"/>'
        '</g>'
        '<text x="76" y="218" class="headline">Room to</text>'
        '<text x="76" y="330" class="headline">browse.</text>'
        f'<image x="78" y="422" width="68" height="68" href="data:image/png;base64,{icon_b64}"/>'
        '<text x="164" y="472" class="brand">Arko</text>'
        '</g>'
        '</svg>\n'
    )
    with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as handle:
        tmp_png = Path(handle.name)
    try:
        render_svg_to_png(og_svg, tmp_png, 1200)
        Image.open(tmp_png).convert("RGB").crop((0, 0, 1200, 630)).save(ROOT / "apps/site/public/og.png", optimize=True)
    finally:
        tmp_png.unlink(missing_ok=True)


def web():
    tile = Image.open(SOURCE / "app-icon.png").convert("RGBA")
    tile.resize((256, 256), LZ).save(ROOT / "apps/site/src/assets/app-icon.png")
    shutil.copyfile(SOURCE / "app-icon.svg", ROOT / "apps/site/src/assets/app-icon.svg")
    mark = Image.open(SOURCE / "mark.png").convert("RGBA")
    mark.resize((512, 512), LZ).save(ROOT / "apps/site/src/assets/arko-mark.png")
    if (ROOT / "apps/dashboard/public/arko-mark.png").parent.exists():
        mark.resize((256, 256), LZ).save(ROOT / "apps/dashboard/public/arko-mark.png")
    tile.resize((64, 64), LZ).save(ROOT / "apps/site/public/favicon.png")
    tile.save(ROOT / "apps/site/public/favicon.ico", sizes=[(16, 16), (32, 32), (48, 48)])
    tile.resize((128, 128), LZ).save(ROOT / "apps/dashboard/public/app-icon.png")
    tile.resize((64, 64), LZ).save(ROOT / "apps/dashboard/public/favicon.png")
    for folder in ("apps/docs", "apps/site/public"):
        shutil.copyfile(OUT / "apple-touch-icon.png", ROOT / folder / ("apple-icon.png" if folder == "apps/docs" else "apple-touch-icon.png"))
    shutil.copyfile(ROOT / "apps/site/public/favicon.ico", ROOT / "apps/docs/public/favicon.ico")
    shutil.copyfile(ROOT / "apps/site/public/favicon.png", ROOT / "apps/docs/icon.png")
    mark_svg = (ROOT / "apps/site/src/assets/arko-mark.svg").read_text().strip()
    inner_paths = re.search(r"<svg[^>]*>(.*)</svg>", mark_svg, re.DOTALL).group(1)
    for logo_name in ("logo-light.svg", "logo-dark.svg"):
        logo_path = ROOT / "apps/docs/public" / logo_name
        if logo_path.exists():
            old = logo_path.read_text()
            updated = re.sub(
                r'(<g transform="[^"]+">).*?(</g>)',
                rf"\1{inner_paths}\2",
                old,
                count=1,
                flags=re.DOTALL,
            )
            logo_path.write_text(updated)
    paint_layers()
    og_card()


def engine():
    if not (ENGINE / "chrome/app/theme/chromium").exists():
        return
    tile = Image.open(SOURCE / "app-icon.png").convert("RGBA")
    theme = ENGINE / "chrome/app/theme/chromium"
    logos = list(ENGINE.glob("**/chromium/product_logo*.png"))
    logos.extend(
        p
        for density in (100, 200)
        if (p := theme.parent / f"default_{density}_percent/common/favicon_ntp.png").exists()
    )
    for path in logos:
        with Image.open(path) as old:
            size = old.width
        side = round(size * .92)
        output = Image.new("RGBA", (size, size))
        margin = (size - side) // 2
        output.paste(tile.resize((side, side), LZ), (margin, margin))
        output.save(path)
    payload = base64.b64encode((theme / "product_logo_256.png").read_bytes()).decode()
    for name in ("product_logo", "product_logo_animation"):
        (theme / f"{name}.svg").write_text(f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="256" height="256" viewBox="0 0 256 256"><image width="256" height="256" xlink:href="data:image/png;base64,{payload}"/></svg>\n')
    sizes = [(n, n) for n in (16, 20, 24, 32, 40, 48, 64, 96, 128, 256)]
    tile.save(ROOT / "scripts/windows/engine/inputs/Arko.ico", sizes=sizes)
    with tempfile.TemporaryDirectory() as directory:
        temp = Path(directory)
        catalog = temp / "Arko.xcassets"
        shutil.copytree(MAC / "AppIcon.appiconset", catalog / "AppIcon.appiconset")
        subprocess.run(["xcrun", "actool", "--compile", temp, "--app-icon", "AppIcon", "--platform", "macosx",
                        "--minimum-deployment-target", "12.0", "--output-partial-info-plist", temp / "icon.plist",
                        catalog], check=True, stdout=subprocess.DEVNULL)
        shutil.copyfile(temp / "AppIcon.icns", theme / "mac/app.icns")
        shutil.copyfile(temp / "Assets.car", theme / "mac/Assets.car")


if __name__ == "__main__":
    import sys

    desktop()
    web()
    if "--engine" in sys.argv[1:]:
        engine()

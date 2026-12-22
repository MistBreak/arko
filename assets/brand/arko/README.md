# Arko icons

The primary icon is an oil-pastel coastal painting of billowing warm parchment-and-terracotta sails (`#FCF3DF` to `#CC7D5C`) over layered celadon (`#9DC2B7`) and Prussian-slate (`#355364`) sea waves. Keep the `back`, `front` and `sun` path IDs in `apps/site/src/assets/arko-mark.svg` for monochrome exports. The macOS layers in `crates/arko-app/resources/AppIcon.icon` define the light, dark and tinted variants.

## Regeneration

Use Python 3 with Pillow and WebP support on a Mac with Xcode 26+ and Icon Composer (`ictool --design-generation 27`). Run from the repository root.

```sh
uv run --with pillow python3 assets/brand/arko/phone_app_icons.py
uv run --with pillow python3 assets/brand/arko/build.py
uv run --with pillow python3 assets/brand/arko/install.py
uv run --with pillow python3 assets/brand/arko/phone_app_icons.py --report
cargo run -p arko-theme --example phone_tinted_app_icons
```

- The primary Icon Composer documents live in `crates/arko-app/resources/AppIcon.icon` and `apps/iphone/App/AppIcon.icon` with vector `.svg` layers and matching 1024 px `.png` masks. Keep light, dark and tinted layers in sync. `source/app-icon.png` is captured from Apple’s native macOS 27 `IconServices` renderer (`actool` + `NSWorkspace.shared.icon(forFile:)`); `source/app-icon.svg` is its pure-vector counterpart.
- `phone_app_icons.py` compiles and renders the icon choices from the palette definitions via native macOS 27 `IconServices` and `ictool --design-generation 27`. It writes `source/app-icon.png`, Mac alternates, iOS alternates, Android adaptive layers and Settings previews. Keep the existing choice identifiers so saved preferences still resolve.
- `crates/arko-theme/examples/phone_tinted_app_icons.rs` renders the phone's sixteen tinted Default icons (each colored preset, light and dark) from the same `WinterIconPalette` the Mac's themed Dock icon uses.
- `build.py` downsamples the native macOS 27 capture for `AppIcon.appiconset`, writes the opaque touch icon, monochrome glyph and separate New Tab animation layers at 1×, 2× and 3× to `output/brand/arko/final/`.
- `install.py` installs the Mac catalog, Dev SVG/PNG layers, New Tab and UI assets, site/docs/dashboard/Raycast icons, Chromium product images and Windows ICO.

## Chromium favicons

The two `components/resources/default_*_percent/chromium/favicon_product.png` files are inputs to the published step 3 patch bases. Keep those originals intact. Generate the current 16 px and 32 px icons in `chrome/app/theme/default_*_percent/common/favicon_ntp.png`. The Chromium and Windows layers install each into both slots in step 4.

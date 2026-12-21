# Fork provenance (for upstream sync / 迭代跟踪)

- **Upstream repo**: https://github.com/ardia-browser/ardia
- **Forked commit**: `55ff89d677c85896fe8be527bc0497c0b5239e45`
- **Commit date**: `2026-12-08T12:04:49-05:00`
- **Commit subject**: `Linux Wayland engine: route keyboard focus on a hosted page subsurface through its host (#7780)`
- **Branch**: `main`
- **Last synced upstream commit**: `5e8f10818545f997dc1390977024b4e058900019`

## License (MUST be retained — do not remove)

- Own sources: Apache-2.0 → `LICENSE.Apache-2.0`
- App + engine (Helium/Chromium patches): GPL-3.0 → `LICENSE`
- Attribution: `NOTICE` (Copyright 2026 Mantra Patel)

## Arko 0.7.1-nightly.1

This snapshot tracks Ardia 0.2.53-nightly.2 plus fixes through the commit above. Arko uses its own product name, app identifiers, artwork, version and release repository. Keep the upstream engine sources, Chromium switches, Objective-C runtime names and archive names intact. The macOS build reads the matching SHA-256 from `packages/arkocore/prebuilt-engines.tsv`. Check the key with `engine/engine-key.sh --platform macos HEAD` before shipping.

Compare the last synced upstream commit with the next upstream revision before applying changes. This fork has independent history. Keep local distribution settings, automation and product assets when porting changes.

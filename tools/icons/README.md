# App icon tools

All icon generators live here. Every script resolves the repo root from its own location, so none of them can write into another checkout.

| Script | Purpose | Output |
|---|---|---|
| `make_icon.swift` | Current production icon renderer (AppKit) | `icon_1024.png` at the repo root |
| `make_icon.py` | Alternate SVG/HTML icon (waveform + mic) | `tools/icon.svg`, `tools/icon.html` (gitignored) |
| `make_icon_variants.swift`, `make_contactsheet.swift` | Explore six variants and a contact sheet | `tools/icon-variants/` (gitignored) |
| `legacy/generate_icon.py` | Earlier dome-squircle icon (needs Pillow). Kept for history only | `icon_1024.png` |
| `make_env_icon.swift`, `make_env_icons.sh` | REQ-012: DEV/TEST framed icons from `icon_1024.png` | `design/env-icons/AppIcon-{DEV,TEST}.icns` |

Production `AppIcon.icns` is never framed. The Xcode post-build phase `tools/apply-env-icon.sh` applies the DEV/TEST icon to non-Release builds only. Run `tools/icons/make_env_icons.sh` after changing the production icon.

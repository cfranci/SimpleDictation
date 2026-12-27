# REQUIREMENTS — SimpleDictation

Onboarded to cf-flow 2026-12-26 (Step 0 = Yes: existing MVP, **refactor and onboard** path). Requirements below were harvested from shipped behavior, the open GitHub issues (#6, #10, #12, #13, #15, #16, #17, #20) and `docs/`; nothing here is a new product decision.

- **Question 1 — MVP?** yes (confirmed by CF). An MVP-style formalization build, not Enterprise. The repo keeps its name (no `-mvp` rename) and ships to paying users at $4.20.
- **Tier:** MVP (confirmed by CF)
- **Project type:** Mac app (plus a Cloudflare Worker for licensing and a static marketing site)
- **Branch rule:** repo uses `dev` and `main`; there is no `testing` branch. CF chooses `dev` or `main` after local testing. No push or merge without CF.
- **Goal:** Offline-first push-to-talk dictation for macOS that types into any app, sold as a one-time license.
- **YouTrack prefix:** SD
- **Platforms:** macOS 14+ (arm64)
- **Stack:** Swift 5.9 / SwiftUI + AppKit, XcodeGen (`project.yml`), WhisperKit, Moonshine, vendored Needle/Whistle (`libneedle.a`), Cloudflare Worker (JS, D1), static HTML site
- **Repos:** `cfranci/SimpleDictation` (single repo, public)

## Account manifest

Names only. No secrets.

| Service | Account / org / project | Notes |
|---|---|---|
| GitHub | cfranci/SimpleDictation | public repo, Git LFS for `libneedle.a` and `*.cact` |
| Domain / Cloudflare | Cloudflare Workers + D1 + Pages | licensing worker in `license/worker`; site deploy via `pages.yml` |
| Payments | Polar.sh (PR #19, sandbox) | replaces Stripe; disposition is a Needs CF item |
| Signing | Apple Developer team PDD4UA34W4 | Developer ID Application cert; notary profile `SD-notary` |
| Analytics | none | not a requirement |

## Roles

- Buyer / user: installs the app, dictates, activates a license key.
- CF (owner): approves merges, releases, pricing and tier.

## Use cases

### UC-1 Dictate into any app
- **Actor:** user
- **Flow:** hold the trigger key, speak, release; text is typed into the focused app.
- **Edge cases:** silence (engines emit filler like "thank you"), missing permissions, no focused text field.

### UC-2 Activate or trial a license
- **Actor:** user
- **Flow:** trial on first run; paste a key to activate; returning 1.x users are recognized once.
- **Edge cases:** reinstall, `defaults` tampering (accepted at this price), offline activation.

### UC-3 Buy a license
- **Actor:** buyer
- **Flow:** site → payment provider → worker webhook → one key, emailed once.
- **Edge cases:** forged signature, wrong product, test-mode event, failed email (retry must reuse the key).

## Non-goals

- Enforcing licenses against a determined local attacker (honor system by design).
- Cloud transcription; Mac App Store distribution (needs sandbox, incompatible with the event tap).
- Bumping the minimum macOS to 26 (see #13).

## Integrations

- Polar.sh / Stripe via the Worker (see account manifest)
- Apple notary service via `notarize-dmg.sh`

## OpenAPI contract

- Stub: none yet. The Worker has about six routes (`/v1/activate`, `/v1/validate`, `/admin/*`, the payment webhook, thank-you page). An `openapi.yaml` is a post-launch refactor item (Needs CF to confirm it applies to a single-repo app).

## Acceptance criteria

One line each (the check hashes the line). Never reuse or renumber an ID; mark `[removed]` or `[superseded:REQ-###]` instead of deleting.

- REQ-001 [active] Given a first-ever 2.0 launch with no prior check, trial start or token When any 1.x-only preference is persisted Then the user is treated as a returning v1 user.
- REQ-002 [active] Given the grandfather check already ran or a trial start or token exists When 1.x preferences are present Then the user is not treated as a returning v1 user.
- REQ-003 [active] Given a first launch where no 1.x-only preference is persisted When the check runs Then the user is not treated as a returning v1 user.
- REQ-004 [active] Given a transcript consisting only of a known silence phrase When it is checked Then it is classified as silence regardless of case and punctuation.
- REQ-005 [active] Given a transcript whose last sentence is a lone silence phrase and the audio tail was silent When trailing silence is stripped Then only that last sentence is removed.
- REQ-006 [active] Given real speech that ends in "Thank you." or "see you" When the audio tail was not silent Then the transcript is returned unchanged.
- REQ-007 [active] Given the app creates the external trigger file When it is first created or an older permissive one exists Then the file is mode 0600 and its directory is mode 0700.
- REQ-008 [active] Given a license key is encoded with Base32 When it is decoded Then the original bytes are returned and invalid characters are rejected.
- REQ-009 [active] Given dictated text or clipboard contents When the app writes any log Then no transcript content is written to `/tmp` or logged unredacted (`tools/check-log-hygiene.sh` passes).
- REQ-010 [active] Given the release build is signed for distribution When `notarize-dmg.sh` runs Then it refuses to notarize unless `codesign -dv --verbose=4` shows `flags=0x10000(runtime)` and library validation is not disabled.
- REQ-011 [active] Given a payment webhook with a bad signature, another product, or test mode When the Worker handles it Then no license key is minted.
- REQ-012 [active] Given any non-production build (DEV or TEST) When its app icon is built Then a visible DEV or TEST border frame is overlaid on the icon, and an unframed icon means production (CF standing rule).
- REQ-013 [active] Given a Release build When it is linked Then its deployment target stays macOS 14.0 and the app does not require macOS 26.
- REQ-014 [active] Given the vendored `libneedle.a` When it is added or replaced Then `Vendor/Needle/NOTICE` records its sha256, minos, sdk and upstream source.
- REQ-015 [active] Given a clipboard entry longer than the menu label When the label is built Then whitespace is collapsed and the label keeps the head plus the last two words, with an over-long last word truncated.

## Design notes

- **REQ-012 icon frame (chosen style, pending CF confirmation):** a 44 px border along the inside edge of the icon's squircle plus a labeled pill at the bottom edge. DEV = orange `#FF9500`, label "DEV"; TEST = purple `#AF52DE`, label "TEST". Generated by `tools/icons/make_env_icons.sh` into `design/env-icons/`. An Xcode post-build phase (`tools/apply-env-icon.sh`) copies the DEV icon into any non-Release build (`SD_BUILD_ENV=TEST` selects TEST). Release is never modified and the build fails if a Release bundle carries a framed icon.
- **Code layout (Round 2):** `SpeechManager` is split into extensions by concern (`+Apple`, `+Whisper`, `+Whistle`, `+Moonshine`, `+Captions`, `+AudioDevices`, `+Delivery`); `private` on shared members was relaxed to module-internal to allow this. `EngineCatalog`, `MediaController`, `CaptionOverlayController`, `DictationSettingsStore` and `DotPreview` moved to their own files.
- **Code layout (Round 3):** the settings store talks to the menu-bar controller through the `StatusBarControlling` protocol; the menu opens Settings/Onboarding through closures wired by the app delegate; `SettingPageID`, `IndicatorPreview` and `ClipboardPreview` moved to leaf files. This removes the Settings/Onboarding/menu-bar import cycle with no behavior change. Icon generators moved to `tools/icons/` (see its README) and now resolve paths from the repo root instead of a hardcoded checkout.
- **Code layout (Round 4):** `StatusBarController` (1,231 lines) is a 277-line core (stored properties, init, small handlers) plus extensions by concern: `+Menu`, `+Engine`, `+Clipboard`, `+Media`, `+Captions`, `+MenuBarDot`, `+Mouse`. Every original line is preserved (checked by a line-multiset comparison); `private(set)`/`private` on shared members was relaxed to module-internal. No automated test covers menu or speech paths, so "no behavior change" rests on the build plus manual checks (see TEST-PLAN Manual).

## Open questions

Each unanswered item is a `Needs CF` task. Do not guess.

- [ ] Polar.sh PR #19 disposition (merge to `main`?) → SD-5, SD-6
- [ ] Post the drafted cf-flow GitHub issue publicly? (draft at `/tmp/simpledictation-cf-flow-issue.md`)
- [ ] #13: macOS 14 build of `libneedle.a` (patch minos / runtime-gate / ask Cactus)
- [ ] REQ-012 icon frame: confirm the chosen DEV (orange) / TEST (purple) border style, and which build configs are non-production (currently every non-Release config is DEV; TEST is opt-in via `SD_BUILD_ENV=TEST`)

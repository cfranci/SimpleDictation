# SimpleDictation — agent rules

Follows the cf-flow conventions in `/Users/cf/Projects/cf-flow` (load only what the stage needs):
`WORKFLOW.md` (stages, branches, review), `TESTING-METHODOLOGY.md` (at the checks stage), `CREATE-PROJECT.md` (setup only).

## Project
- macOS dictation app (Swift/SwiftUI + AppKit, XcodeGen). Licensing Worker in `license/worker`, static site in `site/`.
- Requirements: `REQUIREMENTS.md` (stable `REQ-###`, one line each). Tests trace to them: `TEST-PLAN.md`.
- Tier: MVP (confirmed by CF), a formalization build, not Enterprise. Branches `dev` and `main`, no `testing`; no repo rename.

## Hard rules
- No `git push`, merge, release or deploy without CF. The public repo (`cfranci/SimpleDictation`) gets nothing posted without CF.
- Never read or print the notary/signing key (`~/.apple-signing/...`) or any secret. No `vtool` rewrites, no `notarytool store-credentials` or `submit`, no `LICENSE` change, no deleting or closing branches/PRs, without CF's sign-off.
- Do not bump the minimum macOS to 26 (#13).
- Dictated text must never reach `/tmp` or an unredacted log (REQ-009, `tools/check-log-hygiene.sh`).
- Non-production builds must show a visible DEV or TEST border frame on the app icon; an unframed icon means production (REQ-012).

## Build and test
- `xcodegen generate` (the `.xcodeproj` is generated and gitignored).
- Build: `xcodebuild -project SimpleDictation.xcodeproj -scheme SimpleDictation -configuration Release|Debug build`
- Logic tests (hermetic, no app launch): `xcodebuild test -project SimpleDictation.xcodeproj -scheme SimpleDictationTests -destination 'platform=macOS'`
- Worker tests: `cd license/worker && node --test purchase.test.mjs`
- **Batch-of-5 rule:** run tests in batches of 5. If a batch fails, stop and drill into those exact 5 tests to isolate and fix before the next batch (`-only-testing:SimpleDictationTests/<Suite>/<test>()` for Swift, with the `()`, and check the reported test count since a bad filter runs 0 tests and still succeeds; `--test-name-pattern` for the worker).
- Git LFS is required (`libneedle.a`, `*.cact`).
- Every test carries its token: `@Test("REQ-012#a3f9 ...")` from `flow trace --token REQ-012`. Edit a requirement → rework its test in the same PR.

## Git
- Work on a feature branch off the current clean HEAD. One outcome per branch; split above ~150 changed lines.

# Test plan SD-cf-flow-round-1

Tier: MVP (confirmed by CF). One line per REQ. Tokens from `flow trace --token`.
Run: `xcodebuild test -project SimpleDictation.xcodeproj -scheme SimpleDictationTests -destination 'platform=macOS'` (run `xcodegen generate` first) and `cd license/worker && node --test purchase.test.mjs`.

- REQ-001#939e | UC-2 | unit | `LicenseRulesTests::returningUserOnFirstRun` | fails before: n/a (characterizes shipped rule)
- REQ-002#e0a4 | UC-2 | unit | `LicenseRulesTests::laterLaunchesNeverGrandfather` | characterizes shipped rule
- REQ-003#5816 | UC-2 | unit | `LicenseRulesTests::freshInstallIsNotGrandfathered` | characterizes shipped rule
- REQ-004#a033 | UC-1 | unit | `TranscriptRulesTests::silencePhraseIsCaseAndPunctuationInsensitive` | characterizes shipped rule
- REQ-005#91ba | UC-1 | unit | `TranscriptRulesTests::stripsOnlyTheSilentTrailer` | characterizes shipped rule
- REQ-006#d24a | UC-1 | unit | `TranscriptRulesTests::keepsRealEndings` | characterizes shipped rule
- REQ-007#505a | UC-1 | unit (real tmp files) | `TriggerFilePermissionsTests::createsOwnerOnly`, `::tightensExistingInstall` | fails before commit f4d998b: files were created with the process umask (0644)
- REQ-008#999a | UC-2 | unit | `Base32Tests::roundTripAndRejection` | characterizes shipped rule
- REQ-009#0c71 | UC-1 | script | `RepoInvariantTests::logHygieneScriptPasses` (runs `tools/check-log-hygiene.sh`) | fails if a `/tmp` path or unredacted transcript log is added
- REQ-010#973e | release | static check of script | `RepoInvariantTests::notarizeScriptGatesOnRuntimeFlag` | fails if the exact flag gate is removed or moved after `notarytool submit`
- REQ-011#3b88 | UC-3 | worker integration | `license/worker/purchase.test.mjs` "bad signature, another product, and test mode do not mint a key" | existing test, token comment added
- REQ-012#0370 | build | unit (real icns + build-phase script on temp bundles) | `IconFrameTests::framedIconsDifferFromProduction`, `::borderPixelsAreVisible`, `::nonReleaseBuildsAreFramed`, `::releaseStaysUnframed`, `::rejectsUnknownEnvironmentName`, `::iconToolsAreSelfContained` | fails before: no framed icons or phase existed; Release unchanged is asserted byte-for-byte
- REQ-013#a049 | release | static check | `RepoInvariantTests::deploymentTargetIsMacOS14` | fails if the target is raised
- REQ-014#0c67 | release | file hash | `RepoInvariantTests::noticeMatchesVendoredLibrary` | fails if `libneedle.a` changes without updating NOTICE
- REQ-015#1c07 | UC-1 | unit | `ClipboardPreviewTests::shortEntryIsCollapsed`, `::longEntryKeepsHeadAndTail`, `::longLastWordIsTruncated` | characterizes shipped rule (moved out of the menu-bar controller in Round 3 unchanged)

## Batch-of-5 failure isolation (CF rule)

Run the suites in batches of 5 tests. If any batch of 5 has a failure, stop and drill into those exact 5 tests to isolate and fix before starting the next batch. Do not run on past a red batch.
- Swift logic tests: `xcodebuild test ... -only-testing:SimpleDictationTests/<Suite>/<test>()` for each of the 5 tests in the batch. The trailing `()` is required: without it the filter matches 0 tests and still reports TEST SUCCEEDED. Assert the batch ran the expected count (`Test run with N tests`).
- Worker tests: `node --test --test-name-pattern '<name>' ...` for the 5 tests in the batch.

## Checks

- [x] `flow trace` clean: no ORPHAN, STALE, SUPERSEDED. UNCOVERED: none. Remaining `flow check` findings: LIVE-URL lint on mocked fixture URLs in `license/worker/purchase.test.mjs` (false positives, requests never leave the process), and "diff over 800 lines" (the branch is 25 commits ahead of `origin/dev`; split on merge is CF's call)
- [x] Stale or removed requirements: none this round
- [ ] Bug: n/a
- [ ] Manual (permissions/hardware; also menu-bar menu items and speech engines after the Round 2/4 file splits, which have no automated coverage): mic, Accessibility and Input Monitoring grants; real dictation into a focused app; hold-key latency feel; run on a real macOS 14 machine (#13)

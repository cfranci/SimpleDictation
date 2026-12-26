# Test plan SD-cf-flow-round-1

Tier: MVP (assumed, Needs CF). One line per REQ. Tokens from `flow trace --token`.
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
- REQ-012 | build | NOT YET COVERED | DEV/TEST icon frame not implemented; planned for round 2
- REQ-013#a049 | release | static check | `RepoInvariantTests::deploymentTargetIsMacOS14` | fails if the target is raised
- REQ-014#0c67 | release | file hash | `RepoInvariantTests::noticeMatchesVendoredLibrary` | fails if `libneedle.a` changes without updating NOTICE

- [ ] `flow check` trace clean: no ORPHAN, STALE, SUPERSEDED. UNCOVERED: REQ-012 (warn on MVP)
- [x] Stale or removed requirements: none this round
- [ ] Bug: n/a
- [ ] Manual (permissions/hardware): mic, Accessibility and Input Monitoring grants; real dictation into a focused app; hold-key latency feel; run on a real macOS 14 machine (#13)

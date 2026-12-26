# Third-party notices

SimpleDictation bundles or links the following. Each keeps its own license.

| Component | Used for | License | Where |
|---|---|---|---|
| Cactus Needle engine (`libneedle.a`) and Whistle model (`whistle.cact`) | The "Whistle" on-device speech engine | Apache-2.0 | `Vendor/Needle/LICENSE`, `Vendor/Needle/NOTICE` |
| WhisperKit (argmaxinc) | Whisper engine | MIT | Swift package, see its repository |
| Moonshine (moonshine-ai/moonshine, via moonshine-swift) | Moonshine engine | MIT (code and the English `tiny-en` model this app uses). Upstream's non-English legacy models are non-commercial and are NOT offered by this app. | Swift package, see https://github.com/moonshine-ai/moonshine/blob/main/LICENSE |

The WhisperKit and Moonshine rows were read from their public repositories on
2026-12-25. Re-confirm against the exact resolved package versions before release.
If a non-English Moonshine model is ever added, re-check its license first. Apple frameworks (Speech, AVFoundation, AppKit) are used under the Apple
developer terms.

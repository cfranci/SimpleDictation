# Go live

This branch migrates licensing and checkout to **Polar.sh sandbox**. Do not merge a production Polar cutover, and do not take a real payment, until CF reviews this work and approves live cutover.

Nothing in this file is a secret. Sandbox and production Polar are separate environments.

The binary version in `project.yml` is **1.4.0**. `notarize-dmg.sh` writes `SimpleDictation-1.4.0.dmg`. That build is the paid line (14-day trial, $4.20 unlock, v1 users grandfathered). Sparkle is not shipped.

## What the purchase path does on this branch

1. `site/buy.html` sends the buyer to the Polar Checkout Link in `polarCheckoutURLString` / the Buy button href.
2. Polar Checkout charges the card (sandbox uses Stripe test cards).
3. Polar grants the License Keys benefit, emails the key, and shows it in the Customer Portal.
4. The buyer lands on `thanks.html`, which points them at that email and the Customer Portal. The page does not poll a Worker.
5. The buyer pastes the key into Settings, License. The app calls Polar Customer Portal activate, stores `activation_id` and the machine id, then validates.

The app defaults to `https://sandbox-api.polar.sh` and sends `Polar-Version: 2026-10`. Production would use `https://api.polar.sh`. Leave `polarEnvironment` on `.sandbox` until CF approves live cutover.

## Sandbox constants on this branch

| Constant | Sandbox value |
| --- | --- |
| `polarOrganizationID` | `99d37b13-01b8-4b24-95a9-6d5d88f1dd5a` |
| `polarCheckoutURLString` / Buy button | `https://sandbox-api.polar.sh/v1/checkout-links/polar_cl_RPiMrBmheBekwI0sqR0bf7sTVHyjk95yAkF1r0E7m8d/redirect` |
| `polarOrganizationSlug` | `simpledictation` |
| Customer Portal | `https://sandbox.polar.sh/simpledictation/portal` |
| `polarBenefitID` | `1799465c-2521-445c-8ea3-f14ef9e6d8b2` |
| Product | SimpleDictation, $4.20 one-time, `38d768e2-f18c-4be7-996c-0cccc264aa3e` |
| Checkout success URL | `https://cfranci.github.io/SimpleDictation/thanks.html` |

Production Polar values are not on this branch. They belong only in the later cutover.

## Sandbox testing flow

The sandbox organization, $4.20 product, License Keys benefit (prefix `SD`, 2 activations, customer self-deactivate), and Checkout Link are already created. Test against those sandbox values.

1. Build the Mac app from this branch. Confirm Settings, License shows placeholder `SD-<UUID>`.
2. Open the sandbox Checkout Link. Pay with `4242 4242 4242 4242`, any future expiry, any CVC.
3. Get the key from `https://sandbox.polar.sh/simpledictation/portal`. Sandbox email only arrives for sandbox organization members.
4. Activate in the app. Confirm premium engines stay unlocked after quit and relaunch.
5. Turn Wi-Fi off and relaunch. The cached Polar license should still unlock the app.
6. Deactivate this Mac from Settings, License. Confirm the Polar activation disappears and the key can be activated again.
7. On a Mac that already has a stored `SD1-` token or a grandfather preference, confirm it stays licensed with no Polar key.
8. Redeem a leftover `SD42-` code and confirm the Worker fallback still activates.

Keep the existing Cloudflare Worker running during this test. Existing `SD42-` buyers and Reddit keys still depend on it.

## Production cutover checklist

Run this only after CF reviews the sandbox PR and explicitly approves live cutover.

1. Create the **production** Polar organization, $4.20 product, License Keys benefit (prefix `SD`, 2 activations), and Checkout Link. Production values are not the sandbox values listed above.
2. Set `polarEnvironment` to `.production` in `Sources/LicenseManager.swift`.
3. Replace the sandbox `polarOrganizationID`, `polarCheckoutURLString`, `polarOrganizationSlug`, and `polarBenefitID` with the production values.
4. Replace the sandbox checkout URL and Customer Portal URL in `site/buy.html` and `site/thanks.html` with the production URLs (`https://polar.sh/<production-slug>/portal`).
5. Point the production Checkout Link success URL at `https://cfranci.github.io/SimpleDictation/thanks.html`.
6. Rebuild, notarize, and publish the DMG. Do not ship a sandbox-pointing binary as the paid release.
7. Publish the site only after the production checkout URL is in `buy.html`.
8. Smoke-test a real $4.20 purchase, email/portal key delivery, activation, offline relaunch, and deactivation.
9. Leave the Worker up until CF decides remaining `SD42-` keys no longer need the fallback.

Do not set production Polar values on this PR. This PR is the sandbox review.

## Sign, notarize, and staple the DMG

On your Mac, with a Developer ID Application certificate in the keychain. One time:

```bash
xcrun notarytool store-credentials SD-notary \
  --apple-id YOU@EXAMPLE.COM \
  --team-id TEAMID \
  --password APP_SPECIFIC_PASSWORD
```

```bash
./notarize-dmg.sh SD-notary
xcrun stapler validate SimpleDictation-1.4.0.dmg
spctl -a -vv -t open --context context:primary-signature SimpleDictation-1.4.0.dmg
```

`./build-dmg.sh` builds an ad-hoc DMG. It does not notarize. Do not upload that file as the paid release.

## Publish the v1.4.0 release and keep v1.3.0 available

- Tag `v1.4.0`, attach the stapled DMG, and leave `v1.3.0` downloadable as the last fully free build.
- Notes: 14-day trial, then Apple Speech stays free. $4.20 once unlocks Whisper, Moonshine, and Whistle on two Macs. v1.3.0 users who already used the app stay unlocked.

## Publish the site

GitHub Pages must use GitHub Actions as the source. The Deploy site workflow uploads `site/`. Confirm:

- `https://cfranci.github.io/SimpleDictation/`
- `https://cfranci.github.io/SimpleDictation/buy.html`
- `https://cfranci.github.io/SimpleDictation/thanks.html`

Do not publish a buy page that still points at the sandbox Checkout Link after production cutover. Until CF approves live cutover, the buy page stays on the sandbox Checkout Link.

## Clean-Mac smoke test after production cutover

Use a Mac that has never built this app. Download the release DMG in a browser.

1. Open the DMG, drag SimpleDictation to Applications, and open it. No Gatekeeper warning if the asset is the stapled DMG.
2. Grant Microphone, Accessibility, and Speech Recognition.
3. A premium engine runs during the trial.
4. Pay $4.20 on the live Polar Checkout Link. Confirm the key arrives by email and in the Customer Portal.
5. Settings, License, paste the key, Activate. Quit, turn Wi-Fi off, open the app again. It stays licensed.
6. Deactivate this Mac, then activate again with the same key.
7. https://github.com/cfranci/SimpleDictation/releases/tag/v1.3.0 still downloads.

A grandfather check needs a Mac that already ran v1 and wrote a real preference. That Mac should be licensed with no key.

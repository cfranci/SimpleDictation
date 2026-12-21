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

## Constants that must be filled before sandbox testing

| Constant | File | Placeholder |
| --- | --- | --- |
| `polarOrganizationID` | `Sources/LicenseManager.swift` | `REPLACE_WITH_SANDBOX_ORGANIZATION_ID` |
| `polarCheckoutURLString` | `Sources/LicenseManager.swift` | `https://buy.polar.sh/REPLACE_WITH_SANDBOX_CHECKOUT_LINK` |
| Buy button href | `site/buy.html` | same checkout URL placeholder |
| `polarOrganizationSlug` | `Sources/LicenseManager.swift`, `site/buy.html`, `site/thanks.html` | `REPLACE_WITH_SANDBOX_ORG_SLUG` |
| `polarBenefitID` | `Sources/LicenseManager.swift` | optional, empty until known |

Until those sandbox values are pasted in, checkout links and Polar API calls will not work.

## Sandbox testing flow

Do this on Polar sandbox before any production org exists for SimpleDictation.

1. Sign in at [sandbox.polar.sh](https://sandbox.polar.sh) and create a sandbox organization.
2. Copy the organization id from Settings, Identifiers, and the organization slug.
3. Create a one-time **$4.20 USD** product. Require email.
4. Create a License Keys benefit with prefix `SD`, activation limit **2**, customer deactivation enabled, no expiry. Attach it to the product.
5. Create a Checkout Link. Copy its URL. Optionally set Success URL to `thanks.html`.
6. Paste organization id, slug, checkout URL, and benefit id into the constants above.
7. Build the Mac app from this branch. Confirm Settings, License shows placeholder `SD-<UUID>`.
8. Open the Checkout Link. Pay with `4242 4242 4242 4242`, any future expiry, any CVC.
9. Get the key from the Customer Portal. Sandbox email only arrives for sandbox organization members.
10. Activate in the app. Confirm premium engines stay unlocked after quit and relaunch.
11. Turn Wi-Fi off and relaunch. The cached Polar license should still unlock the app.
12. Deactivate this Mac from Settings, License. Confirm the Polar activation disappears and the key can be activated again.
13. On a Mac that already has a stored `SD1-` token or a grandfather preference, confirm it stays licensed with no Polar key.
14. Redeem a leftover `SD42-` code and confirm the Worker fallback still activates.

Keep the existing Cloudflare Worker running during this test. Existing `SD42-` buyers and Reddit keys still depend on it.

## Production cutover checklist

Run this only after CF reviews the sandbox PR and explicitly approves live cutover.

1. Create the **production** Polar organization, $4.20 product, License Keys benefit (prefix `SD`, 2 activations), and Checkout Link. Production values are not the sandbox values.
2. Set `polarEnvironment` to `.production` in `Sources/LicenseManager.swift`.
3. Replace `polarOrganizationID`, `polarCheckoutURLString`, `polarOrganizationSlug`, and `polarBenefitID` with the production values.
4. Replace the checkout URL and Customer Portal slug in `site/buy.html` and `site/thanks.html`.
5. Point the Checkout Link success URL at `https://cfranci.github.io/SimpleDictation/thanks.html`.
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
spctl -a -vvv -t install SimpleDictation-1.4.0.dmg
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

Do not publish a buy page that still points at a `REPLACE_WITH_SANDBOX_CHECKOUT_LINK` placeholder.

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

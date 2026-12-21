# SimpleDictation License System

Polar.sh issues and validates paid license keys. The macOS app talks to Polar's unauthenticated Customer Portal API. No Polar access token is embedded in the app.

This branch is **sandbox-only**. Do not point checkout, the app, or the public site at production Polar until CF reviews and approves live cutover.

## Architecture

1. Polar is the merchant of record. A one-time $4.20 product grants a License Keys benefit. Polar emails the key and shows it in the Customer Portal.
2. The buyer pastes the key into Settings, License. The app calls Polar with the key, `organization_id`, a device label, and a stable machine condition (`IOPlatformUUID`).
3. Polar endpoints used by the app (no `Authorization` header):
   - `POST /v1/customer-portal/license-keys/activate`
   - `POST /v1/customer-portal/license-keys/validate`
   - `POST /v1/customer-portal/license-keys/deactivate`
4. Sandbox API: `https://sandbox-api.polar.sh` with header `Polar-Version: 2026-10`. Production API: `https://api.polar.sh`. `Sources/LicenseManager.swift` defaults to sandbox.
5. The app stores `activation_id` and the machine condition, caches the last successful validation, and keeps a previously valid license working offline for 14 days.
6. Settings, License can deactivate this Mac, which frees a Polar activation slot.

The Cloudflare Worker, D1 database, `SD1-` tokens, and `SD42-` codes remain in the repo as a **temporary transition fallback**. New sales go through Polar.

## Constants to fill before sandbox testing

These live in `Sources/LicenseManager.swift`. The same checkout URL and portal slug also appear in `site/buy.html` and `site/thanks.html`.

| Constant | Where to copy it from | Placeholder in this PR |
| --- | --- | --- |
| `polarOrganizationID` | Polar sandbox dashboard, Settings, Identifiers | `REPLACE_WITH_SANDBOX_ORGANIZATION_ID` |
| `polarCheckoutURLString` | Polar sandbox Checkout Link URL | `https://buy.polar.sh/REPLACE_WITH_SANDBOX_CHECKOUT_LINK` |
| `polarOrganizationSlug` | Sandbox organization slug, used for the Customer Portal URL | `REPLACE_WITH_SANDBOX_ORG_SLUG` |
| `polarBenefitID` | Optional. License Keys benefit id, so a key for another product cannot unlock this app | empty |

`polarEnvironment` is `.sandbox` in this PR. Leave it there until live cutover.

Never commit a Polar access token, webhook secret, or organization access token. The desktop app does not need one.

## Polar sandbox setup

Use [sandbox.polar.sh](https://sandbox.polar.sh). Sandbox accounts, products, and tokens are separate from production. Nothing in sandbox moves real money.

1. Create a sandbox organization.
2. Create a one-time product at **$4.20 USD**. Require the customer email.
3. Create a License Keys benefit:
   - Prefix: `SD` so keys look like `SD-<UUID>`
   - Limit Activations: **2**
   - Enable customer deactivation in the portal
   - No expiry
4. Attach the benefit to the product.
5. Create a Checkout Link for that product. Set Success URL to `https://cfranci.github.io/SimpleDictation/thanks.html` once the site is published, or leave Polar's confirmation page during early sandbox tests.
6. Copy the organization id, organization slug, checkout URL, and benefit id into the constants above and into the site pages.
7. Pay with Stripe test card `4242 4242 4242 4242`, any future expiry, any CVC.

Sandbox customer emails, including the license key, are delivered only to members of the sandbox organization. Add the tester address under Settings, Members, or use a `you+test@` alias of a member.

## App activation flow

1. Buyer opens Polar Checkout from `site/buy.html` or the in-app Buy button.
2. Polar emails the key and lists it in the Customer Portal (`https://sandbox.polar.sh/<org-slug>/portal` in sandbox).
3. User pastes the key. Placeholder in the app is `SD-<UUID>`.
4. The app activates the Mac, stores `activation_id` plus `IOPlatformUUID`, then validates.
5. Later launches revalidate. If Polar is unreachable, the cached check stays valid for 14 days.
6. Deactivate this Mac calls Polar deactivate with the stored key and `activation_id`, then clears local Polar state.

Validate `404` means the key is unknown, revoked, disabled, expired, or the activation/conditions do not match. The app treats that as unlicensed after dropping the Polar cache.

## Transition fallbacks

These stay until CF decides the old keys can be retired.

- **Grandfathering.** A Mac that already wrote a real v1 preference (`enabledModifiers`, `incrementalMode`, `clipboardCyclingEnabled`, `floatingMicSize`, or `dictationLocale`) stays licensed with no key.
- **Stored `SD1-` tokens.** Existing Worker-issued Ed25519 tokens still verify offline with the embedded public key. No network call.
- **`SD42-XXXX-XXXX-XXXX` codes.** Reddit keys and earlier Stripe buyers still redeem once against `POST /v1/activate` on `https://simpledictation-licenses.api-king.workers.dev`. Keep that Worker running during the transition.

The old Worker runbook (D1, Ed25519 minting, Stripe webhook, admin page) is historical. Do not use it for new Polar sales.

## Support

Buyer keys: Polar Customer Portal, or chaseefrancis1@gmail.com.

A Polar key covers two Macs. Re-activating the same Mac reuses the stored activation when it still validates.

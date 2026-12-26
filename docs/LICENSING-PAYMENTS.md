# SimpleDictation — Licensing & Payments

Polar.sh is the payment and license provider. Polar is merchant of record, hosts Checkout, emails the license key, and exposes an unauthenticated Customer Portal license-key API that a desktop app can call without embedding a secret.

This document describes the Polar architecture on this branch. The build stays on **Polar sandbox** until CF reviews and approves live cutover. The July Lemon Squeezy / Stripe notes that used to live here are retired.

## Why Polar

SimpleDictation sells at exactly **$4.20** once. At that price, merchant-of-record handling of VAT and sales tax matters more than a few cents of processing. Polar also issues license keys and validates activations, so the app does not need a private signing key or a payment webhook of its own.

The app uses the public client endpoints:

| Call | Endpoint | Auth |
| --- | --- | --- |
| Activate this Mac | `POST /v1/customer-portal/license-keys/activate` | none |
| Validate | `POST /v1/customer-portal/license-keys/validate` | none |
| Deactivate this Mac | `POST /v1/customer-portal/license-keys/deactivate` | none |

Every request sends `key` and `organization_id`. Activate also sends `label` and `conditions.machine_id`. Validate and deactivate send the stored `activation_id` and the same machine condition.

Sandbox base URL: `https://sandbox-api.polar.sh` with `Polar-Version: 2026-10`.  
Production base URL: `https://api.polar.sh`.  
This PR defaults to sandbox.

Never ship a Polar access token in the app. Server-only endpoints under `/v1/license-keys/` are not used by SimpleDictation.

## What stays the same

- Price: $4.20 one time. No subscription.
- Trial: 14 days, then Apple Speech stays free. Premium engines degrade; the app never bricks.
- Grandfather: a Mac that already used v1 and wrote a real preference stays unlocked.
- Two Macs per key.
- Direct DMG download. No Mac App Store. No Sparkle in this launch.
- Support: chaseefrancis1@gmail.com.

## Purchase and key delivery

1. `site/buy.html` and the in-app Buy button open the Polar Checkout Link.
2. Polar takes payment, grants the License Keys benefit, and emails the key.
3. The buyer can also copy the key from the Customer Portal.
4. `site/thanks.html` tells the buyer to use that email or portal. It does not poll a Worker and it does not read a Stripe `session_id`.

Checkout success URL can point at `thanks.html`. Polar's own confirmation page is enough if the success URL is left unset.

## App license check

`Sources/LicenseManager.swift` is the only license client.

Order of trust on launch:

1. Grandfathered early user.
2. Stored `SD1-` token, verified offline with the embedded Ed25519 public key.
3. Stored Polar key + `activation_id`, if the last successful validation is within the 14-day offline grace window.
4. Trial or expired.

A Polar activation stores:

- the license key
- Polar `activation_id`
- machine condition (`IOPlatformUUID` via IOKit, persisted UUID fallback)
- timestamp of the last successful validation
- customer email when Polar returns it

Settings, License accepts `SD-<UUID>` Polar keys. It still accepts legacy `SD42-` codes and pasted `SD1-` tokens so existing users are not broken during the transition.

Deactivate this Mac is available for paid licenses. Grandfathered users have no seat to free.

## Offline grace

Polar validation needs the network. Dictation does not. After a successful check, the app caches that result. If Polar cannot be reached, a previously valid license keeps working for 14 days. After that window, the app falls back to trial/expired rules until Polar can be reached again. A definitive Polar rejection (unknown, revoked, disabled, expired, activation mismatch) drops the Polar cache immediately.

## Sandbox values on this branch

- `polarOrganizationID`: `99d37b13-01b8-4b24-95a9-6d5d88f1dd5a`
- `polarCheckoutURLString`: `https://sandbox-api.polar.sh/v1/checkout-links/polar_cl_RPiMrBmheBekwI0sqR0bf7sTVHyjk95yAkF1r0E7m8d/redirect`
- `polarOrganizationSlug`: `simpledictation`
- Customer Portal: `https://sandbox.polar.sh/simpledictation/portal`
- `polarBenefitID`: `1799465c-2521-445c-8ea3-f14ef9e6d8b2`

Production organization id, checkout URL, slug, and benefit id are unset until CF approves live cutover.

Setup steps and the production cutover checklist are in [GO_LIVE.md](GO_LIVE.md). Endpoint details are in [LICENSE-SYSTEM.md](LICENSE-SYSTEM.md).

## Legacy Worker

The Cloudflare Worker under `license/` still activates `SD42-` codes and still holds the Ed25519 private key used for already-issued `SD1-` tokens. Leave it deployed during the transition. New Polar purchases do not mint Worker keys and do not use the Stripe webhook.

## Secrets

Safe to commit: Polar organization id, organization slug, checkout URL, benefit id, Polar API version, Ed25519 **public** key.

Never commit: Polar access tokens, Polar webhook secrets, Ed25519 **private** key, Worker `ADMIN_TOKEN`, notarization credentials.

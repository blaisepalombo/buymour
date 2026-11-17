# BuyMour private-beta measurement

BuyMour uses Firebase Analytics during the private Android beta. Measurement is
deliberately limited to the signals needed to learn whether testers can find and
post sales.

## Recorded events

| Event | Meaning | What it does not mean |
| --- | --- | --- |
| `pilot_app_open` | The app started on a beta installation. | The person completed a task. |
| `listing_detail_open` | A tester opened any sale-detail page. | The tester visited or attended the sale. |
| `directions_request` | A tester tapped **Get directions**. | Maps opened successfully or the tester traveled to the sale. |
| `listing_submission` | A new listing was successfully stored. | An edit, failed upload, or abandoned form. |

No custom event includes a listing ID, title, address, description, category,
photo URL, email address, or precise map coordinates.

Firebase Analytics also supplies standard app, device, operating-system,
session, and general-region information. Android advertising-ID collection and
personalized-ad signals are disabled in the app configuration. Personalized-ad
signals are also disabled in the iOS configuration.

## Minimal return-use signal

A **returning beta installation** is a pseudonymous app installation that records
`pilot_app_open` on at least two different calendar dates. This is intentionally
an installation-level signal, not a claim about a known person's identity.

For the five-tester pilot, review unique and returning users in Firebase
Analytics rather than exporting or joining raw data. Report directions taps as
intent only—never as attendance.

## Before inviting testers

1. Enable Google Analytics for the `buymour` Firebase project if it is not
   already enabled.
2. Install a fresh internal beta build, use each measured action once, and check
   Analytics **DebugView**.
3. Confirm the four event names appear and that no event parameters contain
   listing content or contact information.
4. Keep the in-app **Feedback & privacy** disclosure aligned with this document
   before changing measurement.

## Verification record

On October 8, 2026, an Android 15 emulator running the updated debug build was
placed in Firebase Analytics debug mode. DebugView received `pilot_app_open`,
`listing_detail_open`, `directions_request`, and `listing_submission` from the
expected actions. The active `non_personalized_ads` user property was `1`.

## Web app

Since October 23, 2026 the web app (buymour-app.web.app) records the same four
events through Firebase Analytics (measurement ID `G-SBJDTDCX69`), with ad
storage, ad user data, and ad personalization consent turned off. The old
city pages (`/rexburg`, `/idaho-falls`) now redirect to buymour.com. For
outreach, give every post, ad, or video its own link with `utm_source` and
`utm_campaign` (for example `?utm_source=tiktok&utm_campaign=mckinney-weekly`)
so Analytics shows which one each visit came from.

Facebook fetches every shared link to build its preview. Those visits come
from Meta data centers (Luleå, Dublin, Forest City, Prineville, Altoona) and
last 2–3 seconds; leave them out when counting real visitors.

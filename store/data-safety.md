# Play Console answers: data safety, content rating, target audience

Draft answers for Arrow Bloom v0.11.27 as built. Re-check when ads, purchases,
analytics or cloud save are switched on (each section says what changes).

## Data safety

Does the app collect or share user data? **Yes** (once AdMob is on; today only
the online-play name and id leave the device).

| Data type | Collected | Shared | Why | Optional |
|---|---|---|---|---|
| Device or other IDs (advertising id) | Yes, by the AdMob SDK | Yes, with Google (ads) | Advertising, fraud prevention | No (non-personalised ads still use it) |
| App interactions (moves in online matches) | Yes, only when you play online | No | App functionality | Yes |
| User IDs (random player id made by the game) | Yes, only when you play online | No | App functionality | Yes |
| Name (player name shown online) | Yes, only when you play online | No | App functionality | Yes |
| Purchase history | Yes, when purchases are on (Google Play receipt) | No | App functionality | Yes |
| App activity / diagnostics | **Not yet.** Switch to Yes when the statistics server is turned on | No | Analytics | Yes (Settings, Privacy) |

- Is data encrypted in transit? **Yes** (wss:// relay, https).
- Can users ask for data to be deleted? **Yes**: Settings, Privacy, Delete my data.
- Location, contacts, photos, files, audio, health, financial info, email,
  phone: **not collected**.

## Content rating (IARC questionnaire)

- Category: Game, puzzle.
- Violence, fear, sexuality, language, drugs, gambling: **None**.
  - Bloom Rush and league coin prizes are earned only by play; coins can't be
    cashed out, and no paid random prizes exist. Answer **No** to simulated
    gambling.
- Users can interact/communicate: **Yes, limited**: players see each other's
  name in online races. No chat, no free text, no photos.
- Shares user location: **No**.
- Digital purchases: **Yes** (once Play Billing is on).
- Ads: **Yes** (once AdMob is on).
- Expected rating: Everyone / PEGI 3.

## Target audience and content

- Target age groups: **13-15, 16-17, 18+**. Do not tick under-13 groups: that
  puts the app in the Families programme (only Families-certified ad SDKs,
  teacher-approved review). The game still treats under-13 and unknown-age
  players safely (no personalised ads, no offers, parent check on purchases,
  auto name online).
- "Could the app unintentionally appeal to children?" Answer honestly **Yes**
  (bright puzzle art) and explain the age question in Settings and the
  under-13 rules above.
- Ads: **Contains ads**.
- News app: No. COVID-19 app: No. Government app: No.
- Financial features: None.

## Store settings

- App or game: Game. Free.
- Countries: all, Arabic and English listings.
- Privacy policy: https://yasserlhmd.github.io/arrow-bloom/privacy.html
  (replace CONTACT_EMAIL in tools/pwa/privacy.html with the support email first).

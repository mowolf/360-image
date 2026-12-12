# Submission checklist (App Store Connect)

The app, the in-app purchase and the texts are ready. In-app purchases were tested in
TestFlight (sandbox). What is left happens in App Store Connect, roughly in this order.

## 1. Before you can submit
- [ ] **Paid Apps agreement** active (Business → Agreements), with bank account and tax forms.
      Production purchases fail without it, even if sandbox purchases worked.
- [ ] **EU trader status** (Business → your account → *Digital Services Act*). Required to be
      on the EU storefronts. An app that charges money is normally a *trader*: your address,
      phone number and e-mail are then shown on the product page. If it is not set, the app is
      not available in the EU.
- [ ] **Privacy policy online.** Replace `_your support e-mail here_` in `privacy-policy.md`,
      then host it (e.g. GitHub Pages). You need its URL below.
- [ ] **Support page online** (a simple page with a contact e-mail is enough).

## 2. App Information (left sidebar)
- [ ] Name `Pano 360 – Photo Sphere`, subtitle (EN + DE): `metadata/*/name.txt`, `subtitle.txt`
- [ ] Category: Photo & Video (secondary: Travel, optional)
- [ ] Content rights: *No, it does not contain, show, or access third-party content*
- [ ] Age rating questionnaire: everything "None"/"No" → 4+
- [ ] Privacy Policy URL (from step 1)

## 3. Pricing and Availability
- [ ] Price: **Free** (the app itself), all countries
- [ ] **Turn off** "Make this app available" on Mac (Apple silicon) and Apple Vision Pro:
      the capture needs ARKit world tracking on an iPhone

## 4. App Privacy
- [ ] Data collection: **No, we do not collect data from this app** → "Data Not Collected"
      (details in `app-privacy.md`)

## 5. In-app purchase (Monetization → In-App Purchases)
- [ ] `com.moritzwolf.pano360.unlimited`, Non-Consumable, 4,99 € price point,
      EN + DE localization (`in-app-purchase.md`)
- [ ] Review screenshot: the unlock card, `screenshots/raw/en-US/91-unlock.png`
      (Settings → "Unlock unlimited panoramas" shows it without using up the free panoramas)
- [ ] Status must be **Ready to Submit**. Optional: Family Sharing on

## 6. Version 1.0.0 (iOS App → 1.0 Prepare for Submission)
- [ ] **Screenshots:** upload `screenshots/en-US/*.png` and `screenshots/de-DE/*.png`
      (6.9" iPhone, 1320 × 2868, in file order; see `screenshots.md`). Smaller iPhone sizes
      are generated automatically
- [ ] Promotional text, description, keywords (EN + DE): `metadata/*/`
- [ ] Support URL (required), Marketing URL (optional)
- [ ] Copyright: `2026 Moritz Wolf`
- [ ] **Build:** pick the latest TestFlight build (pushes to `main` upload one automatically).
      Export compliance is already answered in the build (`ITSAppUsesNonExemptEncryption = NO`)
- [ ] **In-App Purchases and Subscriptions:** select *Pano 360 Unlimited*. The first IAP must
      be submitted together with an app version
- [ ] App Review Information: sign-in **not required**; contact name, phone, e-mail;
      notes from `review-notes.md`
- [ ] Version release: manual or automatic after approval

## 7. Submit
- [ ] *Add for Review* → *Submit to App Review*. First reviews usually take 1–3 days.

## Optional
- Accessibility Nutrition Labels (App Store Connect → Accessibility): optional for now.
- "What's New" is not shown for 1.0; `release_notes.txt` is for later versions.
- The app is localized into 31 languages (`App/Localizable.xcstrings`, permission prompts in
  `App/InfoPlist.xcstrings`); the store lists them automatically. The store listing texts
  exist only in English and German – other languages show the English listing unless you
  add localized listings in App Store Connect.

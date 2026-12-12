# App Store submission kit

Everything needed to fill in App Store Connect for **Pano 360**. Copy the texts into
App Store Connect → your app → *App Information* / *1.0 Prepare for Submission*.

| File | Where it goes in App Store Connect |
| --- | --- |
| `metadata/en-US/name.txt` | App Information → Name (max 30 chars, must be unique on the store) |
| `metadata/en-US/subtitle.txt` | App Information → Subtitle (max 30) |
| `metadata/en-US/promotional_text.txt` | Version → Promotional Text (max 170, editable anytime) |
| `metadata/en-US/description.txt` | Version → Description (max 4000) |
| `metadata/en-US/keywords.txt` | Version → Keywords (max 100, comma-separated) |
| `metadata/en-US/release_notes.txt` | Version → What's New (not shown for 1.0) |
| `metadata/de-DE/*` | Optional German localization |
| `privacy-policy.md` | Host it publicly (e.g. GitHub Pages) → App Information → Privacy Policy URL |
| `app-privacy.md` | App Privacy questionnaire answers ("Data Not Collected") |
| `review-notes.md` | Version → App Review Information → Notes |
| `screenshots.md` | The App Store screenshots and how they are made |
| `screenshots/` | Ready-to-upload screenshots (6.9", EN + DE), plus the raw ones and the unlock screen |
| `in-app-purchase.md` | Setting up the "Pano 360 Unlimited" in-app purchase |
| `CHECKLIST.md` | **Start here:** everything still to do in App Store Connect, in order |

Other settings:
- **Category:** Primary *Photo & Video*, secondary *Travel* (optional)
- **Age rating:** 4+. Answer "None"/"No" to every question of the age rating questionnaire,
  including the newer ones (user-generated content, messaging, unrestricted web access,
  in-app controls, medical/wellness, advertising): the app has none of these.
- **Price:** Free download with one in-app purchase (see `in-app-purchase.md`), no ads
- **Export compliance:** already declared in the build (`ITSAppUsesNonExemptEncryption = NO`)
- **Support URL / Marketing URL:** required / optional. A GitHub Pages page works.
- **Copyright:** e.g. `2026 Moritz Wolf`
- **Device:** iPhone only (`TARGETED_DEVICE_FAMILY = 1`). Note: iPads with ARKit can still install
  iPhone-only apps in compatibility mode, and App Review sometimes tests on iPad. The app works
  there in a portrait iPhone-sized window.
- **Mac (Apple silicon) / Vision Pro availability:** turn **off** in Pricing and Availability
  ("Make this app available" on Mac and Apple Vision Pro). ARKit world tracking and the camera
  flow do not exist there.

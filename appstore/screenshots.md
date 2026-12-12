# Screenshots

Ready to upload, for the **6.9" iPhone display** (1320 × 2868, portrait, no transparency).
App Store Connect generates the smaller iPhone sizes from these.

| Folder | Content |
|---|---|
| `screenshots/en-US/`, `screenshots/de-DE/` | The 5 store screenshots with captions; upload in file order |
| `screenshots/raw/<lang>/` | The same without captions, plus `90-settings` and `91-unlock` (in-app purchase review screenshot) |
| `screenshots/captions.json` | Caption texts per language |

The set:
1. **Capture**: the dot inside the circle, a photo about to be taken. "Follow the dot"
2. **Viewer**: a panorama the app stitched itself. "Look around in 360°"
3. **Stitching**: the progress screen. "No cloud, no account"
4. **Viewer**: an indoor/sunset scene. "Indoors and outdoors"
5. **Gallery**: several panoramas. "All your panoramas"

## Regenerating

```sh
scripts/screenshots/make-screenshots.sh            # en-US and de-DE
scripts/screenshots/make-screenshots.sh fr-FR      # another language (add its captions first)
```

This runs the app in the iOS Simulator with sample data (see the main README). The sample scenes
are CC0 panoramas from [Poly Haven](https://polyhaven.com), so they may be used freely. Panorama 2
is the app's own stitch of a synthetic capture made from one of them. All captions match features
described in the listing (on-device stitching, HDR, motion viewer, sharing) and name no other brands. For other languages, add the captions
to `captions.json`; the app UI in the screenshots is localized automatically.

You can replace any of them with screenshots from a real iPhone (side button + volume up);
`screenshot-tool frame` adds the same captions to any 1320 × 2868 image.

#if DEBUG || SCREENSHOTS
import UIKit

/// Setup for the App Store screenshots (scripts/screenshots/, Debug or `SCREENSHOTS` builds only).
/// The Simulator has no camera or ARKit, so the UI test launches the app with:
/// - `PANO_SEED_DIR`: a folder whose `Panoramas/` and `Captures/` are copied into Documents
///   (sample panoramas for the gallery, a pending capture that is stitched at launch);
/// - `PANO_CAPTURE_BACKDROP`: an image shown instead of the live camera, with a staged capture.
enum ScreenshotMode {
    private static let environment = ProcessInfo.processInfo.environment

    static var isActive: Bool { environment["PANO_SEED_DIR"] != nil }

    static let captureBackdrop: UIImage? = environment["PANO_CAPTURE_BACKDROP"].flatMap(UIImage.init(contentsOfFile:))

    static func seedDocuments() {
        guard let seed = environment["PANO_SEED_DIR"].map(URL.init(fileURLWithPath:)) else { return }
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for name in ["Panoramas", "Captures"] {
            let dest = docs.appendingPathComponent(name, isDirectory: true)
            try? fm.removeItem(at: dest)
            try? fm.copyItem(at: seed.appendingPathComponent(name, isDirectory: true), to: dest)
        }
    }
}
#endif

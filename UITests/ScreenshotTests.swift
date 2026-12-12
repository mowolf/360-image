import XCTest

/// Walks through the app in the Simulator and saves the App Store screenshots.
/// Run via scripts/screenshots/make-screenshots.sh, which prepares the sample data and passes:
/// SCREENSHOT_DIR (output), PANO_SEED_DIR and PANO_CAPTURE_BACKDROP (see App/Support/ScreenshotMode.swift).
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!
    private var outputDirectory: URL?

    override func setUp() {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        outputDirectory = env["SCREENSHOT_DIR"].map(URL.init(fileURLWithPath:))
        app = XCUIApplication()
        for key in ["PANO_SEED_DIR", "PANO_CAPTURE_BACKDROP"] {
            if let value = env[key] { app.launchEnvironment[key] = value }
        }
        app.launchArguments += ["-onboardingSeen", "YES"]
        if let language = env["SCREENSHOT_LANGUAGE"] {
            app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", language]
        }
    }

    func testScreenshots() throws {
        app.launch()

        // The seeded pending capture is stitched at launch; the result opens in the viewer.
        let cancel = app.buttons["cancelStitch"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 20))
        sleep(3)
        snapshot("03-stitching")
        let newCapture = app.buttons["newCapture"]
        XCTAssertTrue(newCapture.waitForExistence(timeout: 900), "Stitching did not finish")
        sleep(3)
        app.swipeRight()
        sleep(2)
        snapshot("02-viewer")
        newCapture.tap()

        let gallery = app.buttons["gallery"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 10))
        sleep(2)
        snapshot("01-capture")

        gallery.tap()
        let panoramas = app.buttons.matching(identifier: "panorama")
        XCTAssertTrue(panoramas.firstMatch.waitForExistence(timeout: 10))
        sleep(3)
        snapshot("05-gallery")

        panoramas.element(boundBy: 1).tap()
        sleep(3)
        snapshot("04-viewer")
        app.buttons["back"].tap()

        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 5))
        app.buttons["settings"].tap()
        XCTAssertTrue(app.buttons["unlock"].waitForExistence(timeout: 5))
        snapshot("90-settings")
        app.buttons["unlock"].tap()
        sleep(2)
        snapshot("91-unlock")
    }

    private func snapshot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let outputDirectory {
            try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: outputDirectory.appendingPathComponent("\(name).png"))
        }
    }
}

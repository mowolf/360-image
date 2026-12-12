import SwiftUI

@main
struct PanoramaApp: App {
    @State private var library: PanoramaLibrary
    @State private var store = Store()

    init() {
        #if DEBUG || SCREENSHOTS
        ScreenshotMode.seedDocuments()
        #endif
        _library = State(initialValue: PanoramaLibrary())
        // No capture session exists yet at launch, so anything left in tmp is from an
        // interrupted session (crash / force quit) or an old export.
        CaptureStore.cleanUpTemporaryFiles()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
                .environment(store)
                .preferredColorScheme(.dark)
        }
    }
}

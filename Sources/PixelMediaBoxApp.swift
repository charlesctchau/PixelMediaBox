import SwiftUI

@main
struct PixelMediaBoxApp: App {
    init() {
        // Picked videos/photos and exports are copied into tmp; clear leftovers from earlier runs.
        let tmp = FileManager.default.temporaryDirectory
        if let files = try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) {
            for f in files { try? FileManager.default.removeItem(at: f) }
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.light) // Pastel backdrop is optimized for light mode
        }
    }
}

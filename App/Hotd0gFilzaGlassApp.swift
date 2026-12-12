import SwiftUI

@main
struct Hotd0gFilzaGlassApp: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                FilzaBrowserView(startPath: "/private/var/mobile/Library")
            }
        }
    }
}

import SwiftUI

@main
struct TarnFSApp: App {
    @State private var model = AppModel.live()

    var body: some Scene {
        // One window: the app has one sign-in.
        Window("TarnFS", id: "main") {
            ContentView(model: model)
        }
        .windowResizability(.contentSize)
    }
}

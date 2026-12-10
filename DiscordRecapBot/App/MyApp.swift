import SwiftUI

@main struct MyApp: App {
    @State private var model = RecapModel()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
        }

        // The streamable awards show stage, one window per server.
        WindowGroup("Award Show Stage", id: StageView.windowID, for: String.self) { $guildID in
            if let guildID {
                StageView(model: model, guildID: guildID)
            }
        }
        .defaultSize(width: 1280, height: 720)
        .windowResizability(.contentMinSize)
    }
}

import SwiftUI

@main
struct PullclipApp: App {
    @State private var engine = DownloadEngine()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(engine)
                .frame(minWidth: 540, idealWidth: 640, minHeight: 560, idealHeight: 740)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 640, height: 740)
    }
}

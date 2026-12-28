import SwiftUI

@main
struct PullclipApp: App {
    @State private var engine = DownloadEngine()
    @State private var updateManager = UpdateManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(engine)
                .environment(updateManager)
                .frame(minWidth: 540, idealWidth: 640, minHeight: 560, idealHeight: 740)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 640, height: 740)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(LocalizationStore.shared.t("Check for Updates…", "检查更新…")) {
                    updateManager.presentManualCheck()
                }
            }
        }
    }
}

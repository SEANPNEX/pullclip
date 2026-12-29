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
                .frame(minWidth: 540, idealWidth: 660, minHeight: 580, idealHeight: 780)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 660, height: 780)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(LocalizationStore.shared.t("Check for Updates…", "检查更新…")) {
                    updateManager.presentManualCheck()
                }
            }
        }
    }
}

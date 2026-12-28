import SwiftUI

struct SettingsView: View {
    @Environment(DownloadEngine.self) private var engine
    @Environment(UpdateManager.self) private var updateManager
    @State private var l10n = LocalizationStore.shared

    var body: some View {
        @Bindable var bindableEngine = engine
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(l10n.t("Language", "语言"))
                Spacer()
                Picker("", selection: $l10n.language) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .labelsHidden()
                .frame(width: 190)
            }

            HStack {
                Text(l10n.t("Use browser cookies", "使用浏览器 Cookie"))
                Spacer()
                Picker("", selection: $bindableEngine.cookiesBrowser) {
                    ForEach(BrowserCookies.allCases, id: \.self) { browser in
                        Text(browser.displayName).tag(browser)
                    }
                }
                .labelsHidden()
                .frame(width: 190)
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("Save folder", "保存目录"))
                    Text(engine.status.outputDir.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Button(l10n.t("Choose…", "选择…")) { engine.chooseOutputFolder() }
                Button(l10n.t("Open", "打开")) { engine.openOutputFolder() }
            }

            Divider()

            HStack {
                let ytVer = engine.status.ytDlpVersion ?? (engine.status.hasYtDlp ? "installed" : "missing")
                let ffStatus = engine.status.hasFfmpeg ? "✓" : "✗"
                let jsStatus = engine.status.jsRuntimeName ?? "none"
                Text("yt-dlp \(ytVer) · ffmpeg \(ffStatus) · JS: \(jsStatus)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await engine.updateYtDlp() }
                } label: {
                    if engine.isUpdatingYtDlp {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(l10n.t("Update yt-dlp", "更新 yt-dlp"))
                    }
                }
                .disabled(engine.isUpdatingYtDlp)
            }

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("Pullclip v\(updateManager.currentVersion.description)", "Pullclip v\(updateManager.currentVersion.description)"))
                        .font(.callout.weight(.medium))
                    if let release = updateManager.activeRelease, updateManager.hasAvailableUpdate {
                        Text(l10n.t("Update available: \(release.tagName)", "有可用更新：\(release.tagName)"))
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                    } else {
                        Text(l10n.t("In-place self-update via GitHub Releases", "通过 GitHub Releases 自动就地更新"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(l10n.t(
                    updateManager.hasAvailableUpdate ? "Install Update…" : "Check for Updates",
                    updateManager.hasAvailableUpdate ? "安装更新…" : "检查更新"
                )) {
                    updateManager.presentManualCheck()
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }
}

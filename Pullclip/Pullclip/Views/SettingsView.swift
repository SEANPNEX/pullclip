import SwiftUI

struct SettingsView: View {
    @Environment(DownloadEngine.self) private var engine
    @Environment(UpdateManager.self) private var updateManager
    @State private var l10n = LocalizationStore.shared

    var body: some View {
        @Bindable var bindableEngine = engine
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(l10n.t("Language", "语言"), systemImage: "globe")
                    .font(.callout.weight(.medium))
                Spacer()
                Picker("", selection: $l10n.language) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .labelsHidden()
                .frame(width: 196)
            }

            HStack {
                Label(l10n.t("Browser cookies", "浏览器 Cookie"), systemImage: "person.badge.key")
                    .font(.callout.weight(.medium))
                Spacer()
                Picker("", selection: $bindableEngine.cookiesBrowser) {
                    ForEach(BrowserCookies.allCases, id: \.self) { browser in
                        Text(browser.displayName).tag(browser)
                    }
                }
                .labelsHidden()
                .frame(width: 196)
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(l10n.t("Save folder", "保存目录"), systemImage: "folder")
                        .font(.callout.weight(.medium))
                    Text(engine.status.outputDir.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Button(l10n.t("Choose…", "选择…")) { engine.chooseOutputFolder() }
                    .buttonStyle(SecondaryActionButtonStyle())
                Button(l10n.t("Open", "打开")) { engine.openOutputFolder() }
                    .buttonStyle(SecondaryActionButtonStyle())
            }

            Divider()

            HStack(spacing: 8) {
                let ytVer = engine.status.ytDlpVersion ?? (engine.status.hasYtDlp ? "ok" : "missing")
                toolPill(name: "yt-dlp \(ytVer)", ok: engine.status.hasYtDlp)
                toolPill(name: "ffmpeg", ok: engine.status.hasFfmpeg)
                if let js = engine.status.jsRuntimeName {
                    toolPill(name: js, ok: true)
                }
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
                .buttonStyle(SecondaryActionButtonStyle())
                .disabled(engine.isUpdatingYtDlp)
            }

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pullclip v\(updateManager.currentVersion.description)")
                        .font(.callout.weight(.semibold))
                    if let release = updateManager.activeRelease, updateManager.hasAvailableUpdate {
                        Text(l10n.t("Update available: \(release.tagName)", "有可用更新：\(release.tagName)"))
                            .font(.caption)
                            .foregroundStyle(PullclipTheme.brandAccent)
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
                .buttonStyle(SecondaryActionButtonStyle())
            }
        }
        .pullclipCard(cornerRadius: 14, padding: 14)
    }

    private func toolPill(name: String, ok: Bool) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(ok ? PullclipTheme.success : PullclipTheme.warning)
                .frame(width: 6, height: 6)
            Text(name)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(PullclipTheme.sunkenTrack, in: Capsule())
    }
}

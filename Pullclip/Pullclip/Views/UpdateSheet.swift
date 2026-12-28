import SwiftUI

struct UpdateSheet: View {
    @Environment(UpdateManager.self) private var updateManager
    @Environment(\.dismiss) private var dismiss
    private let l10n = LocalizationStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                Text(l10n.t("Software Update", "应用更新"))
                    .font(.headline)
                Spacer()
                Text("v\(updateManager.currentVersion.description)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            contentBody

            HStack {
                Button(l10n.t("Release Page", "发布页")) {
                    updateManager.openReleasePage()
                }
                .buttonStyle(.link)

                Spacer()

                actionButtons
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    @ViewBuilder
    private var contentBody: some View {
        switch updateManager.state {
        case .idle, .checking:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(l10n.t("Checking for updates…", "正在检查更新…"))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 16)

        case .upToDate:
            Label(
                l10n.t(
                    "Pullclip v\(updateManager.currentVersion.description) is up to date.",
                    "Pullclip v\(updateManager.currentVersion.description) 已是最新版本。"
                ),
                systemImage: "checkmark.circle.fill"
            )
            .foregroundStyle(.green)
            .padding(.vertical, 12)

        case .available(let release):
            releaseDetails(release)

        case .downloading(let release, let progress):
            releaseDetails(release)
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: progress)
                Text(l10n.t(
                    "Downloading \(release.macAsset?.name ?? release.tagName)… \(Int(progress * 100))%",
                    "正在下载 \(release.macAsset?.name ?? release.tagName)… \(Int(progress * 100))%"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

        case .readyToInstall(let release, _):
            releaseDetails(release)
            Label(
                l10n.t("Update verified and ready to install.", "更新包校验通过，准备就地替换安装。"),
                systemImage: "checkmark.shield.fill"
            )
            .font(.callout)
            .foregroundStyle(.green)

        case .installing(let release):
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(l10n.t(
                    "Installing \(release.tagName) and relaunching…",
                    "正在就地替换安装 \(release.tagName) 并重启…"
                ))
            }
            .padding(.vertical, 12)

        case .error(let message):
            VStack(alignment: .leading, spacing: 8) {
                Label(l10n.t("Update failed", "更新失败"), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func releaseDetails(_ release: ReleaseInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(l10n.t(
                "New version available: \(release.tagName)",
                "发现新版本：\(release.tagName)"
            ))
            .font(.subheadline.weight(.semibold))

            if !release.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ScrollView {
                    Text(release.body)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 160)
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        switch updateManager.state {
        case .available(let release):
            Button(l10n.t("Skip", "跳过此版本")) {
                updateManager.skipVersion(release.version)
                dismiss()
            }
            Button(l10n.t("Update & Relaunch", "下载并更新重启")) {
                Task { await updateManager.downloadAndInstallUpdate() }
            }
            .buttonStyle(.borderedProminent)

        case .readyToInstall:
            Button(l10n.t("Install & Relaunch", "安装并重启")) {
                Task { await updateManager.downloadAndInstallUpdate() }
            }
            .buttonStyle(.borderedProminent)

        case .downloading, .installing:
            Button(l10n.t("Hide", "隐藏")) { dismiss() }

        case .error:
            Button(l10n.t("Close", "关闭")) { dismiss() }
            Button(l10n.t("Retry", "重试")) {
                Task { await updateManager.checkForUpdates(manual: true) }
            }
            .buttonStyle(.borderedProminent)

        case .idle, .checking, .upToDate:
            Button(l10n.t("Close", "关闭")) { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
    }
}

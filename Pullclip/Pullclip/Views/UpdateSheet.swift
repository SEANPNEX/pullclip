import SwiftUI

struct UpdateSheet: View {
    @Environment(UpdateManager.self) private var updateManager
    @Environment(\.dismiss) private var dismiss
    private let l10n = LocalizationStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(PullclipTheme.brandGradient)
                        .frame(width: 36, height: 36)
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("Software Update", "应用更新"))
                        .font(.headline)
                    Text("Pullclip v\(updateManager.currentVersion.description)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            contentBody

            Divider()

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
        .frame(width: 450)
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
            .foregroundStyle(PullclipTheme.success)
            .padding(.vertical, 12)

        case .available(let release):
            releaseDetails(release)

        case .downloading(let release, let progress):
            releaseDetails(release)
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(PullclipTheme.sunkenTrack)
                        Capsule()
                            .fill(PullclipTheme.brandGradient)
                            .frame(width: max(4, geo.size.width * CGFloat(min(max(progress, 0), 1))))
                    }
                }
                .frame(height: 6)

                Text(l10n.t(
                    "Downloading \(release.macAsset?.name ?? release.tagName)… \(Int(progress * 100))%",
                    "正在下载 \(release.macAsset?.name ?? release.tagName)… \(Int(progress * 100))%"
                ))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

        case .readyToInstall(let release, _):
            releaseDetails(release)
            Label(
                l10n.t("Update verified and ready to install.", "更新包校验通过，准备就地替换安装。"),
                systemImage: "checkmark.shield.fill"
            )
            .font(.callout)
            .foregroundStyle(PullclipTheme.success)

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
                    .foregroundStyle(PullclipTheme.warning)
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
                .background(PullclipTheme.sunkenTrack, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
            .buttonStyle(SecondaryActionButtonStyle())
            Button(l10n.t("Update & Relaunch", "下载并更新重启")) {
                Task { await updateManager.downloadAndInstallUpdate() }
            }
            .buttonStyle(PrimaryActionButtonStyle(compact: true))

        case .readyToInstall:
            Button(l10n.t("Install & Relaunch", "安装并重启")) {
                Task { await updateManager.downloadAndInstallUpdate() }
            }
            .buttonStyle(PrimaryActionButtonStyle(compact: true))

        case .downloading, .installing:
            Button(l10n.t("Hide", "隐藏")) { dismiss() }
                .buttonStyle(SecondaryActionButtonStyle())

        case .error:
            Button(l10n.t("Close", "关闭")) { dismiss() }
                .buttonStyle(SecondaryActionButtonStyle())
            Button(l10n.t("Retry", "重试")) {
                Task { await updateManager.checkForUpdates(manual: true) }
            }
            .buttonStyle(PrimaryActionButtonStyle(compact: true))

        case .idle, .checking, .upToDate:
            Button(l10n.t("Close", "关闭")) { dismiss() }
                .buttonStyle(SecondaryActionButtonStyle())
                .keyboardShortcut(.defaultAction)
        }
    }
}

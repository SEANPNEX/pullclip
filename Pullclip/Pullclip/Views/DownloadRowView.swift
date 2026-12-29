import SwiftUI

struct DownloadRowView: View {
    @Environment(DownloadEngine.self) private var engine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let job: DownloadJob
    private let l10n = LocalizationStore.shared

    var body: some View {
        HStack(spacing: 12) {
            thumbnailView

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(job.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(modeBadgeText)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(PullclipTheme.sunkenTrack, in: Capsule())
                        .foregroundStyle(.secondary)
                }

                Text(statusLine)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(statusColor)
                    .lineLimit(job.status == .error ? 2 : 1)

                if job.status.isActive {
                    progressBar
                }
            }

            HStack(spacing: 4) {
                if job.status.isActive {
                    rowActionButton(icon: "xmark", help: l10n.t("Cancel", "取消")) {
                        engine.cancelJob(id: job.id)
                    }
                } else if job.status == .done {
                    rowActionButton(icon: "arrow.up.forward.square", help: l10n.t("Open", "打开")) {
                        engine.openJobFile(job)
                    }
                    rowActionButton(icon: "folder", help: l10n.t("Show in Finder", "在访达中显示")) {
                        engine.revealJobFile(job)
                    }
                } else {
                    rowActionButton(icon: "arrow.clockwise", help: l10n.t("Retry", "重试")) {
                        engine.retryJob(id: job.id)
                    }
                    rowActionButton(icon: "xmark", help: l10n.t("Remove", "移除")) {
                        engine.removeJob(id: job.id)
                    }
                }
            }
        }
        .pullclipCard(cornerRadius: 13, padding: 10)
    }

    private var thumbnailView: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let thumb = job.thumbnail, let url = URL(string: thumb) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFill()
                        default: fallbackThumb
                        }
                    }
                } else {
                    fallbackThumb
                }
            }
            .frame(width: 54, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(PullclipTheme.hairline, lineWidth: 1)
            )

            if job.status == .done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(PullclipTheme.success)
                    .background(Circle().fill(PullclipTheme.cardSurface).padding(1))
                    .offset(x: 3, y: 3)
            } else if job.status == .error {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(PullclipTheme.danger)
                    .background(Circle().fill(PullclipTheme.cardSurface).padding(1))
                    .offset(x: 3, y: 3)
            }
        }
    }

    private var fallbackThumb: some View {
        ZStack {
            PullclipTheme.siteColor(for: job.site).opacity(0.14)
            Image(systemName: PullclipTheme.siteIcon(for: job.site))
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(PullclipTheme.siteColor(for: job.site))
        }
    }

    @ViewBuilder
    private var progressBar: some View {
        let isDeterminate = job.status == .downloading || job.status == .converting
        if isDeterminate {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(PullclipTheme.sunkenTrack)
                    Capsule()
                        .fill(PullclipTheme.brandGradient)
                        .frame(width: max(4, geo.size.width * CGFloat(min(max(job.progress, 0), 100) / 100.0)))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: job.progress)
                }
            }
            .frame(height: 4)
        } else {
            ProgressView()
                .progressViewStyle(.linear)
                .tint(PullclipTheme.brandAccent)
        }
    }

    private func rowActionButton(icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(PullclipTheme.sunkenTrack, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(TactilePressButtonStyle())
        .help(help)
    }

    private var modeBadgeText: String {
        switch job.mode {
        case .gif:
            if job.start != nil || job.end != nil {
                let s = URLClassifier.formatDuration(job.start ?? 0)
                let e = job.end.map { URLClassifier.formatDuration($0) } ?? l10n.t("end", "结尾")
                return "GIF \(s)–\(e)"
            }
            return "GIF"
        case .audio:
            return "M4A"
        case .video:
            return job.quality == .best ? "MP4" : "MP4 \(job.quality.rawValue)p"
        }
    }

    private var statusColor: Color {
        switch job.status {
        case .done: return PullclipTheme.success
        case .error: return PullclipTheme.danger
        default: return .secondary
        }
    }

    private var localizedActiveStatus: String {
        switch job.status {
        case .queued: return l10n.t("Waiting…", "排队中…")
        case .starting: return l10n.t("Preparing…", "准备中…")
        case .downloading: return l10n.t("Downloading", "下载中")
        case .processing: return l10n.t("Finishing up…", "处理中…")
        case .converting: return l10n.t("Making GIF", "转换 GIF 中")
        case .cancelled: return l10n.t("Cancelled", "已取消")
        case .done: return l10n.t("Saved", "已保存")
        case .error: return l10n.t("Failed", "失败")
        }
    }

    private var statusLine: String {
        switch job.status {
        case .error:
            return job.error ?? l10n.t("Failed", "失败")
        case .done:
            let ext = (job.files.first.map { URL(fileURLWithPath: $0).pathExtension.uppercased() }) ?? ""
            let size = URLClassifier.formatSize(job.fileSizeBytes)
            return [l10n.t("Saved", "已保存"), ext, size].filter { !$0.isEmpty }.joined(separator: " · ")
        case .cancelled:
            return localizedActiveStatus
        default:
            var parts = [localizedActiveStatus]
            if job.status == .downloading || job.status == .converting {
                parts.append("\(Int(job.progress))%")
            }
            let spd = URLClassifier.formatSpeed(job.speedBytesPerSec)
            if !spd.isEmpty { parts.append(spd) }
            if let eta = job.etaSeconds, eta > 0 {
                parts.append(l10n.t("\(URLClassifier.formatDuration(Double(eta))) left", "剩余 \(URLClassifier.formatDuration(Double(eta)))"))
            }
            return parts.joined(separator: " · ")
        }
    }
}

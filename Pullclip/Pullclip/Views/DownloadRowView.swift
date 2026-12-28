import SwiftUI

struct DownloadRowView: View {
    @Environment(DownloadEngine.self) private var engine
    let job: DownloadJob
    private let l10n = LocalizationStore.shared

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if let thumb = job.thumbnail, let url = URL(string: thumb) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFill()
                        default: Color.secondary.opacity(0.15)
                        }
                    }
                } else {
                    Color.secondary.opacity(0.15)
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(job.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                Text(statusLine)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(statusColor)
                    .lineLimit(job.status == .error ? 2 : 1)

                if job.status.isActive {
                    if job.status == .downloading || job.status == .converting {
                        ProgressView(value: job.progress, total: 100)
                            .progressViewStyle(.linear)
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                    }
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                if job.status.isActive {
                    Button { engine.cancelJob(id: job.id) } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.t("Cancel", "取消"))
                } else if job.status == .done {
                    Button { engine.openJobFile(job) } label: {
                        Image(systemName: "arrow.up.forward.square")
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.t("Open", "打开"))

                    Button { engine.revealJobFile(job) } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.t("Show in Finder", "在访达中显示"))
                } else {
                    Button { engine.removeJob(id: job.id) } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.t("Remove", "移除"))
                }
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator.opacity(0.4)))
    }

    private var statusColor: Color {
        switch job.status {
        case .done: return .green
        case .error: return .red
        default: return .secondary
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
        default:
            var parts: [String] = []
            switch job.mode {
            case .gif: parts.append("GIF")
            case .audio: parts.append(l10n.t("Audio", "音频"))
            case .video:
                parts.append(job.quality == .best ? l10n.t("Video", "视频") : "Video \(job.quality.rawValue)p")
            }
            parts.append(job.status.rawValue.capitalized)
            if job.status == .downloading || job.status == .converting {
                parts.append("\(Int(job.progress))%")
            }
            let spd = URLClassifier.formatSpeed(job.speedBytesPerSec)
            if !spd.isEmpty { parts.append(spd) }
            if let eta = job.etaSeconds, eta > 0 {
                parts.append("\(URLClassifier.formatDuration(Double(eta))) left")
            }
            return parts.joined(separator: " · ")
        }
    }
}

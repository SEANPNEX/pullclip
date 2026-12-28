import SwiftUI

struct MediaPreviewCard: View {
    let probe: ProbeResult
    @Binding var selectedItemIndex: Int
    @Binding var selectedMode: DownloadMode
    @Binding var selectedQuality: VideoQuality
    @Binding var selectedGifWidth: Int
    @Binding var selectedGifFps: Int
    @Binding var gifStart: Double?
    @Binding var gifEnd: Double?
    let hasFfmpeg: Bool
    let onSelectItem: () -> Void
    let onDownload: () -> Void

    private let l10n = LocalizationStore.shared

    private var item: MediaItem {
        probe.items[min(selectedItemIndex, probe.items.count - 1)]
    }

    private var gifOk: Bool {
        item.gifOk && (hasFfmpeg || item.gifKind == .file)
    }

    private var isDirectFile: Bool {
        item.gifKind == .file
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                thumbnailView
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(probe.site.displayName)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(.secondary.opacity(0.15), in: Capsule())
                        if item.nativeGif {
                            Text("GIF")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.16), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    Text(item.title)
                        .font(.headline)
                        .lineLimit(2)
                    if !item.uploader.isEmpty {
                        Text(item.uploader)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }

            if probe.items.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(probe.items.enumerated()), id: \.offset) { idx, entry in
                            let labelPrefix = entry.audioOnly ? "Audio" : (entry.nativeGif ? "GIF" : "Video")
                            let durSuffix = entry.duration.map { " · \(URLClassifier.formatDuration($0))" } ?? ""
                            Button("\(labelPrefix) \(idx + 1)\(durSuffix)") {
                                selectedItemIndex = idx
                                onSelectItem()
                            }
                            .buttonStyle(.bordered)
                            .tint(idx == selectedItemIndex ? .accentColor : .secondary)
                        }
                    }
                }
            }

            Picker("", selection: $selectedMode) {
                if !isDirectFile {
                    Text(l10n.t("Video (MP4)", "视频 (MP4)")).tag(DownloadMode.video)
                    Text(l10n.t("Audio (M4A)", "音频 (M4A)")).tag(DownloadMode.audio)
                }
                Text("GIF").tag(DownloadMode.gif)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            modeOptionsView

            Button {
                onDownload()
            } label: {
                Label(downloadButtonTitle, systemImage: "arrow.down.circle.fill")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .disabled(selectedMode == .gif && !gifOk)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }

    @ViewBuilder
    private var thumbnailView: some View {
        let size = item.vertical ? CGSize(width: 84, height: 148) : CGSize(width: 160, height: 90)
        ZStack(alignment: .bottomTrailing) {
            if let thumbStr = item.thumbnail, let url = URL(string: thumbStr) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        Color.secondary.opacity(0.15)
                    }
                }
            } else {
                Color.secondary.opacity(0.15)
            }
            if let dur = item.duration, dur > 0 {
                Text(URLClassifier.formatDuration(dur))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 5))
                    .foregroundStyle(.white)
                    .padding(6)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private var modeOptionsView: some View {
        switch selectedMode {
        case .video:
            let qualities = URLClassifier.availableQualities(for: item, site: probe.site)
            HStack(spacing: 8) {
                Text(l10n.t("Quality", "画质"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .leading)
                ForEach(qualities, id: \.self) { q in
                    let title: String = if q == .best {
                        item.heights.first.map { "Best · \($0)p" } ?? "Best"
                    } else {
                        "\(q.rawValue)p"
                    }
                    Button(title) { selectedQuality = q }
                        .buttonStyle(.bordered)
                        .tint(selectedQuality == q ? .accentColor : .secondary)
                }
            }
        case .audio:
            Text(l10n.t("M4A (AAC) · original quality, plays on any device", "M4A (AAC) · 原始音质，全设备兼容"))
                .font(.caption)
                .foregroundStyle(.secondary)
        case .gif:
            if isDirectFile {
                Text(l10n.t("Original GIF file · saved as-is", "原始 GIF 文件 · 直接保存"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text(l10n.t("Size", "尺寸"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .leading)
                        ForEach(URLClassifier.gifWidths, id: \.self) { w in
                            Button("\(w)px") { selectedGifWidth = w }
                                .buttonStyle(.bordered)
                                .tint(selectedGifWidth == w ? .accentColor : .secondary)
                        }
                    }
                    HStack(spacing: 8) {
                        Text(l10n.t("Smooth", "帧率"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .leading)
                        ForEach(URLClassifier.gifFps, id: \.self) { f in
                            Button("\(f) fps") { selectedGifFps = f }
                                .buttonStyle(.bordered)
                                .tint(selectedGifFps == f ? .accentColor : .secondary)
                        }
                    }
                    if let dur = item.duration, dur > 0 {
                        RangeSliderView(duration: dur, start: $gifStart, end: $gifEnd)
                    }
                }
            }
        }
    }

    private var downloadButtonTitle: String {
        switch selectedMode {
        case .video: return l10n.t("Download video", "下载视频")
        case .audio: return l10n.t("Download audio", "下载音频")
        case .gif: return l10n.t("Download GIF", "下载 GIF")
        }
    }
}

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

    @Namespace private var modeNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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

    private var availableModes: [DownloadMode] {
        isDirectFile ? [.gif] : DownloadMode.allCases
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                thumbnailView
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        SiteChip(site: probe.site, isDirectGif: isDirectFile)
                        if item.nativeGif && !isDirectFile {
                            Text("GIF")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(PullclipTheme.brandAccent.opacity(0.15), in: Capsule())
                                .foregroundStyle(PullclipTheme.brandAccent)
                        }
                        if item.audioOnly {
                            Label(l10n.t("Audio only", "纯音频"), systemImage: "waveform")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.secondary.opacity(0.14), in: Capsule())
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text(item.title)
                        .font(.headline)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        if !item.uploader.isEmpty {
                            Text(item.uploader)
                                .lineLimit(1)
                        }
                        if let maxH = item.heights.first {
                            if !item.uploader.isEmpty {
                                Text("·")
                            }
                            Text("\(maxH)p")
                                .monospacedDigit()
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            if probe.items.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(probe.items.enumerated()), id: \.offset) { idx, entry in
                            let prefix = entry.audioOnly
                                ? l10n.t("Audio", "音频")
                                : (entry.nativeGif ? "GIF" : l10n.t("Video", "视频"))
                            let durSuffix = entry.duration.map { " · \(URLClassifier.formatDuration($0))" } ?? ""
                            PillToggleButton(
                                title: "\(prefix) \(idx + 1)\(durSuffix)",
                                isSelected: idx == selectedItemIndex
                            ) {
                                selectedItemIndex = idx
                                onSelectItem()
                            }
                        }
                    }
                }
            }

            modeSwitcher

            modeOptionsView
                .animation(reduceMotion ? .easeOut(duration: 0.14) : .easeOut(duration: 0.18), value: selectedMode)

            Button {
                onDownload()
            } label: {
                Label(downloadButtonTitle, systemImage: downloadButtonIcon)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryActionButtonStyle())
            .disabled(isDownloadDisabled)
        }
        .pullclipCard(cornerRadius: 16, padding: 16)
    }

    private var isDownloadDisabled: Bool {
        if selectedMode == .gif && !gifOk { return true }
        if selectedMode == .video && item.audioOnly { return true }
        return false
    }

    private var modeSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(availableModes, id: \.self) { mode in
                let disabled = isModeDisabled(mode)
                let selected = selectedMode == mode
                Button {
                    guard !disabled else { return }
                    withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.24, bounce: 0.08)) {
                        selectedMode = mode
                    }
                } label: {
                    VStack(spacing: 2) {
                        Text(modeTitle(mode))
                            .font(.callout.weight(.semibold))
                        Text(modeSubtitle(mode, disabled: disabled))
                            .font(.caption2)
                            .foregroundStyle(selected ? .secondary : .tertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(PullclipTheme.cardSurface)
                                .shadow(color: Color.black.opacity(0.08), radius: 3, x: 0, y: 1)
                                .matchedGeometryEffect(id: "modeCapsule", in: modeNamespace)
                        }
                    }
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(disabled)
                .opacity(disabled ? 0.42 : 1.0)
            }
        }
        .padding(4)
        .background(PullclipTheme.sunkenTrack, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(PullclipTheme.hairline, lineWidth: 1)
        )
    }

    private func isModeDisabled(_ mode: DownloadMode) -> Bool {
        switch mode {
        case .video: return isDirectFile || item.audioOnly
        case .audio: return isDirectFile
        case .gif: return !gifOk
        }
    }

    private func modeTitle(_ mode: DownloadMode) -> String {
        switch mode {
        case .video: return l10n.t("Video", "视频")
        case .audio: return l10n.t("Audio", "音频")
        case .gif: return "GIF"
        }
    }

    private func modeSubtitle(_ mode: DownloadMode, disabled: Bool) -> String {
        switch mode {
        case .video:
            return item.audioOnly ? l10n.t("No video", "无视频") : "MP4"
        case .audio:
            return (item.audioOnly && !hasFfmpeg) ? "OGG" : "M4A"
        case .gif:
            if isDirectFile { return l10n.t("Original", "原图") }
            if !item.gifOk { return l10n.t("No video", "无视频") }
            if !hasFfmpeg { return l10n.t("Needs ffmpeg", "需 ffmpeg") }
            return l10n.t("Animated", "动图")
        }
    }

    @ViewBuilder
    private var thumbnailView: some View {
        let size = item.vertical ? CGSize(width: 82, height: 146) : CGSize(width: 164, height: 92)
        ZStack(alignment: .bottomTrailing) {
            if let thumbStr = item.thumbnail, let url = URL(string: thumbStr) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .empty:
                        ShimmerBlock(cornerRadius: 11)
                    default:
                        fallbackThumb
                    }
                }
            } else {
                fallbackThumb
            }
            if let dur = item.duration, dur > 0 {
                Text(URLClassifier.formatDuration(dur))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .foregroundStyle(.white)
                    .padding(6)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(PullclipTheme.hairline, lineWidth: 1)
        )
    }

    private var fallbackThumb: some View {
        ZStack {
            PullclipTheme.siteColor(for: probe.site).opacity(0.12)
            Image(systemName: item.audioOnly ? "waveform" : PullclipTheme.siteIcon(for: probe.site))
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(PullclipTheme.siteColor(for: probe.site).opacity(0.8))
        }
    }

    @ViewBuilder
    private var modeOptionsView: some View {
        switch selectedMode {
        case .video:
            let qualities = URLClassifier.availableQualities(for: item, site: probe.site)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(l10n.t("Quality", "画质"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: 58, alignment: .leading)
                    ForEach(qualities, id: \.self) { q in
                        let title: String = if q == .best {
                            item.heights.first.map { "Best · \($0)p" } ?? l10n.t("Best", "最高")
                        } else {
                            "\(q.rawValue)p"
                        }
                        PillToggleButton(title: title, isSelected: selectedQuality == q) {
                            selectedQuality = q
                        }
                    }
                }
                Text(hasFfmpeg
                     ? l10n.t("MP4 (H.264 + AAC) · compatible across macOS, iOS, Windows & Android", "MP4 (H.264 + AAC) · 全平台兼容")
                     : l10n.t("MP4 · limited to single-stream formats without ffmpeg", "MP4 · 未安装 ffmpeg 时仅限单流格式"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        case .audio:
            Text(item.audioOnly && !hasFfmpeg
                 ? l10n.t("OGG · original voice audio", "OGG · 原始语音音频")
                 : l10n.t("M4A (AAC) · original quality, plays on any device", "M4A (AAC) · 原始音质，全设备兼容"))
                .font(.caption)
                .foregroundStyle(.secondary)

        case .gif:
            if isDirectFile {
                Text(l10n.t("Original GIF file · saved directly without re-encoding", "原始 GIF 文件 · 无损直接保存"))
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
                            PillToggleButton(title: "\(w)px", isSelected: selectedGifWidth == w) {
                                selectedGifWidth = w
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        Text(l10n.t("Smooth", "帧率"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .leading)
                        ForEach(URLClassifier.gifFps, id: \.self) { f in
                            PillToggleButton(title: "\(f) fps", isSelected: selectedGifFps == f) {
                                selectedGifFps = f
                            }
                        }
                    }
                    if let dur = item.duration, dur > 0 {
                        RangeSliderView(duration: dur, start: $gifStart, end: $gifEnd)
                    }
                    Text(l10n.t("Longest side cap · smaller size and fps produce lighter GIFs.", "按最长边缩放 · 更低尺寸和帧率文件更小。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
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

    private var downloadButtonIcon: String {
        switch selectedMode {
        case .video: return "arrow.down.circle.fill"
        case .audio: return "waveform.circle.fill"
        case .gif: return "sparkles.rectangle.stack.fill"
        }
    }
}

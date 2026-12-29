import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(DownloadEngine.self) private var engine
    @Environment(UpdateManager.self) private var updateManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let l10n = LocalizationStore.shared

    @State private var urlInput = ""
    @State private var isProbing = false
    @State private var probeResult: ProbeResult?
    @State private var selectedItemIndex = 0
    @State private var selectedMode: DownloadMode = .video
    @State private var selectedQuality: VideoQuality = .best
    @State private var selectedGifWidth = 480
    @State private var selectedGifFps = 15
    @State private var gifStart: Double? = nil
    @State private var gifEnd: Double? = nil
    @State private var showSettings = false
    @State private var isDropTargeted = false
    @FocusState private var isUrlFocused: Bool

    private var detectedSite: SiteKind? {
        guard let url = URLClassifier.extractURL(from: urlInput) else { return nil }
        return URLClassifier.classifySite(url)
    }

    private var detectedDirectGif: Bool {
        guard let url = URLClassifier.extractURL(from: urlInput) else { return false }
        return URLClassifier.isDirectGifURL(url)
    }

    private var toolsReady: Bool {
        engine.status.hasFfmpeg && engine.status.hasYtDlp
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            PullclipTheme.canvasBackground
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerBar

                    if showSettings {
                        SettingsView()
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }

                    if !toolsReady {
                        warningBanner
                    }

                    urlInputCard

                    if isProbing {
                        probingSkeletonCard
                            .transition(.opacity)
                    } else if let probe = probeResult, !probe.items.isEmpty {
                        MediaPreviewCard(
                            probe: probe,
                            selectedItemIndex: $selectedItemIndex,
                            selectedMode: $selectedMode,
                            selectedQuality: $selectedQuality,
                            selectedGifWidth: $selectedGifWidth,
                            selectedGifFps: $selectedGifFps,
                            gifStart: $gifStart,
                            gifEnd: $gifEnd,
                            hasFfmpeg: engine.status.hasFfmpeg,
                            onSelectItem: { applyItemDefaults() },
                            onDownload: { startDownload() }
                        )
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
                    }

                    downloadsSection
                }
                .padding(.horizontal, 22)
                .padding(.top, 14)
                .padding(.bottom, 32)
                .frame(maxWidth: 660)
                .frame(maxWidth: .infinity)
            }

            if let toast = engine.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text(toast)
                        .font(.callout.weight(.medium))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.primary, in: Capsule())
                .foregroundStyle(.background)
                .shadow(color: Color.black.opacity(0.2), radius: 12, x: 0, y: 6)
                .padding(.bottom, 18)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .easeOut(duration: 0.22), value: showSettings)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .easeOut(duration: 0.22), value: isProbing)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .easeOut(duration: 0.22), value: probeResult != nil)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .easeOut(duration: 0.2), value: engine.toastMessage)
        .sheet(isPresented: Binding(
            get: { updateManager.isSheetPresented },
            set: { updateManager.isSheetPresented = $0 }
        )) {
            UpdateSheet()
                .environment(updateManager)
        }
        .task {
            await updateManager.checkForUpdates(manual: false)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(PullclipTheme.brandGradient)
                    .frame(width: 34, height: 34)
                    .shadow(color: PullclipTheme.brandAccent.opacity(0.32), radius: 6, x: 0, y: 2)
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("Pullclip")
                    .font(.title3.weight(.semibold))
                Text(l10n.t("Local media & GIF studio", "本地媒体与 GIF 转换器"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                showSettings = true
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(toolsReady ? PullclipTheme.success : PullclipTheme.warning)
                        .frame(width: 7, height: 7)
                    Text(toolsReady
                         ? l10n.t("Ready", "就绪")
                         : l10n.t("Setup", "待配置"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(PullclipTheme.sunkenTrack, in: Capsule())
                .overlay(Capsule().strokeBorder(PullclipTheme.hairline, lineWidth: 1))
            }
            .buttonStyle(TactilePressButtonStyle())
            .help(l10n.t("Tool status & settings", "工具状态与设置"))

            if let release = updateManager.activeRelease, updateManager.hasAvailableUpdate {
                Button {
                    updateManager.presentManualCheck()
                } label: {
                    Label(
                        l10n.t("Update \(release.tagName)", "更新 \(release.tagName)"),
                        systemImage: "arrow.down.circle.fill"
                    )
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(PrimaryActionButtonStyle(compact: true))
            }

            Button {
                showSettings.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(showSettings ? PullclipTheme.brandAccent : Color.primary)
                    .frame(width: 34, height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(showSettings ? PullclipTheme.brandAccent.opacity(0.14) : PullclipTheme.sunkenTrack)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                showSettings ? PullclipTheme.brandAccent.opacity(0.6) : PullclipTheme.hairline,
                                lineWidth: 1
                            )
                    )
            }
            .buttonStyle(TactilePressButtonStyle())
            .help(l10n.t("Settings", "设置"))
        }
    }

    private var warningBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(PullclipTheme.warning)
                .font(.system(size: 14))
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                if !engine.status.hasYtDlp {
                    Text(l10n.t(
                        "yt-dlp not found. Open Settings → Update yt-dlp to install it automatically.",
                        "未找到 yt-dlp，打开设置 → 更新 yt-dlp 即可一键下载安装。"
                    ))
                    .font(.callout.weight(.medium))
                }
                if !engine.status.hasFfmpeg {
                    Text(l10n.t(
                        "ffmpeg not found. GIF conversion and HD merging require ffmpeg.",
                        "未找到 ffmpeg，GIF 转换与高清合并需要 ffmpeg。"
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if !engine.status.hasYtDlp {
                Button(l10n.t("Settings", "去设置")) {
                    showSettings = true
                }
                .buttonStyle(SecondaryActionButtonStyle())
            }
        }
        .padding(12)
        .background(PullclipTheme.warning.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(PullclipTheme.warning.opacity(0.28), lineWidth: 1)
        )
    }

    private var urlInputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    if detectedDirectGif {
                        Image(systemName: "sparkles.rectangle.stack.fill")
                            .foregroundStyle(PullclipTheme.brandAccent)
                    } else if let site = detectedSite {
                        Image(systemName: PullclipTheme.siteIcon(for: site))
                            .foregroundStyle(PullclipTheme.siteColor(for: site))
                    } else {
                        Image(systemName: "link")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 24)
                .animation(.easeOut(duration: 0.16), value: detectedSite)

                TextField(
                    l10n.t("Paste or drop a YouTube, X, Bilibili, Telegram or .gif link", "粘贴或拖入 YouTube、X、Bilibili、Telegram 或 .gif 链接"),
                    text: $urlInput
                )
                .textFieldStyle(.plain)
                .font(.body)
                .focused($isUrlFocused)
                .onSubmit { triggerProbe() }

                if !urlInput.isEmpty {
                    Button {
                        urlInput = ""
                        probeResult = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .font(.system(size: 14))
                    }
                    .buttonStyle(.plain)
                    .help(l10n.t("Clear", "清空"))
                }

                Button {
                    if let str = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !str.isEmpty {
                        urlInput = str
                        triggerProbe()
                    } else {
                        engine.showToast(l10n.t("Clipboard is empty", "剪贴板为空"))
                    }
                } label: {
                    Label(l10n.t("Paste", "粘贴"), systemImage: "doc.on.clipboard")
                }
                .buttonStyle(SecondaryActionButtonStyle())

                Button {
                    triggerProbe()
                } label: {
                    HStack(spacing: 6) {
                        if isProbing {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(l10n.t("Fetch", "解析"))
                    }
                }
                .buttonStyle(PrimaryActionButtonStyle(compact: true))
                .disabled(isProbing || urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(PullclipTheme.cardSurface)
                    .shadow(
                        color: isUrlFocused
                            ? PullclipTheme.brandAccent.opacity(0.16)
                            : Color.black.opacity(0.04),
                        radius: isUrlFocused ? 12 : 8,
                        x: 0,
                        y: 2
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isDropTargeted
                            ? PullclipTheme.brandAccent
                            : (isUrlFocused ? PullclipTheme.brandAccent.opacity(0.85) : PullclipTheme.hairline),
                        style: isDropTargeted ? StrokeStyle(lineWidth: 2, dash: [6]) : StrokeStyle(lineWidth: isUrlFocused ? 1.5 : 1)
                    )
            )
            .onDrop(of: [.url, .plainText], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers)
            }

            HStack(spacing: 6) {
                ForEach([SiteKind.youtube, .x, .bilibili, .telegram], id: \.rawValue) { site in
                    SiteChip(site: site)
                        .opacity(detectedSite == nil || detectedSite == site ? 0.92 : 0.42)
                }
                SiteChip(site: .other, isDirectGif: true)
                    .opacity(detectedSite == nil || detectedDirectGif ? 0.92 : 0.42)
                Spacer()
            }
            .animation(.easeOut(duration: 0.16), value: detectedSite)
        }
    }

    private var probingSkeletonCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                ShimmerBlock(cornerRadius: 10)
                    .frame(width: 160, height: 90)
                VStack(alignment: .leading, spacing: 8) {
                    ShimmerBlock(cornerRadius: 6)
                        .frame(width: 72, height: 18)
                    ShimmerBlock(cornerRadius: 6)
                        .frame(height: 16)
                    ShimmerBlock(cornerRadius: 6)
                        .frame(width: 180, height: 14)
                }
                Spacer(minLength: 0)
            }
            ShimmerBlock(cornerRadius: 10)
                .frame(height: 36)
            ShimmerBlock(cornerRadius: 10)
                .frame(height: 40)
        }
        .pullclipCard(cornerRadius: 16, padding: 16)
    }

    private var downloadsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(l10n.t("DOWNLOADS", "下载列表"))
                    .font(.caption.weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)

                if !engine.jobs.isEmpty {
                    let activeCount = engine.jobs.filter(\.status.isActive).count
                    Text(activeCount > 0 ? "\(activeCount) / \(engine.jobs.count)" : "\(engine.jobs.count)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(
                                activeCount > 0
                                    ? PullclipTheme.brandAccent.opacity(0.15)
                                    : PullclipTheme.sunkenTrack
                            )
                        )
                        .foregroundStyle(activeCount > 0 ? PullclipTheme.brandAccent : .secondary)
                }

                Spacer()

                if engine.jobs.contains(where: { !$0.status.isActive }) {
                    Button(l10n.t("Clear finished", "清除已完成")) {
                        engine.clearFinished()
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 6)

            if engine.jobs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(l10n.t("Your downloads will appear here", "你的下载任务将显示在这里"))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(l10n.t("Paste a link or drop a URL onto the bar above to start.", "粘贴链接或拖入网址到上方输入框即可开始。"))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .padding(.horizontal, 16)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(PullclipTheme.sunkenTrack.opacity(0.6))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        .foregroundStyle(PullclipTheme.hairline)
                )
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(engine.jobs) { job in
                        DownloadRowView(job: job)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }
                }
                .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.28, bounce: 0.05), value: engine.jobs.map(\.id))
            }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let text = url?.absoluteString else { return }
                    Task { @MainActor in
                        urlInput = text
                        triggerProbe()
                    }
                }
                return true
            }
            if provider.canLoadObject(ofClass: String.self) {
                _ = provider.loadObject(ofClass: String.self) { str, _ in
                    guard let text = str?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
                    Task { @MainActor in
                        urlInput = text
                        triggerProbe()
                    }
                }
                return true
            }
        }
        return false
    }

    private func triggerProbe() {
        let raw = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        isProbing = true
        Task {
            defer { isProbing = false }
            do {
                let res = try await engine.probe(text: raw)
                probeResult = res
                selectedItemIndex = 0
                urlInput = res.url
                applyItemDefaults()
            } catch {
                probeResult = nil
                engine.showToast(URLClassifier.cleanError(error.localizedDescription))
            }
        }
    }

    private func applyItemDefaults() {
        guard let probe = probeResult, selectedItemIndex < probe.items.count else { return }
        let item = probe.items[selectedItemIndex]
        gifStart = nil
        gifEnd = nil
        let gifOk = item.gifOk && (engine.status.hasFfmpeg || item.gifKind == .file)
        if item.audioOnly {
            selectedMode = .audio
        } else if item.nativeGif && gifOk {
            selectedMode = .gif
        } else {
            selectedMode = .video
        }
        let qualities = URLClassifier.availableQualities(for: item, site: probe.site)
        if !qualities.contains(selectedQuality) {
            selectedQuality = .best
        }
    }

    private func startDownload() {
        guard let probe = probeResult, selectedItemIndex < probe.items.count else { return }
        let item = probe.items[selectedItemIndex]
        let req = DownloadRequest(
            url: probe.url,
            site: probe.site,
            mode: selectedMode,
            quality: selectedQuality,
            itemIndex: selectedItemIndex,
            width: selectedGifWidth,
            fps: selectedGifFps,
            start: selectedMode == .gif && item.gifKind != .file ? gifStart : nil,
            end: selectedMode == .gif && item.gifKind != .file ? gifEnd : nil,
            cookiesBrowser: engine.cookiesBrowser,
            title: item.title,
            thumbnail: item.thumbnail,
            duration: item.duration,
            isDirectGif: item.gifKind == .file,
            telegramItem: probe.site == .telegram ? item : nil
        )
        do {
            try engine.enqueue(req)
            engine.showToast(l10n.t("Added to downloads", "已加入下载队列"))
        } catch {
            engine.showToast(URLClassifier.cleanError(error.localizedDescription))
        }
    }
}

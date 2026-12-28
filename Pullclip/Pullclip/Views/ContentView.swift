import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(DownloadEngine.self) private var engine
    @Environment(UpdateManager.self) private var updateManager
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

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerBar

                    if showSettings {
                        SettingsView()
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if !engine.status.hasFfmpeg || !engine.status.hasYtDlp {
                        warningBanner
                    }

                    urlInputCard

                    Text(l10n.t(
                        "Works with YouTube (incl. Shorts), X / Twitter, Bilibili and public Telegram post links.",
                        "支持 YouTube（含 Shorts）、X / Twitter、Bilibili 以及公开 Telegram 帖子链接。"
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)

                    if isProbing {
                        ProgressView(l10n.t("Fetching link info…", "正在解析链接…"))
                            .frame(maxWidth: .infinity)
                            .padding(24)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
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
                    }

                    downloadsSection
                }
                .padding(20)
                .frame(maxWidth: 660)
                .frame(maxWidth: .infinity)
            }

            if let toast = engine.toastMessage {
                Text(toast)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.primary, in: Capsule())
                    .foregroundStyle(.background)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showSettings)
        .animation(.easeInOut(duration: 0.2), value: engine.toastMessage)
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
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.accentColor)
                    .frame(width: 32, height: 32)
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
            }
            Text("Pullclip")
                .font(.title3.weight(.semibold))
            Spacer()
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
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            Button {
                showSettings.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16))
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.bordered)
            .help(l10n.t("Settings", "设置"))
        }
    }

    private var warningBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !engine.status.hasYtDlp {
                Label(
                    l10n.t("yt-dlp not found. Click Settings → Update yt-dlp to download it.", "未找到 yt-dlp，可在设置中一键下载更新。"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.orange)
            }
            if !engine.status.hasFfmpeg {
                Label(
                    l10n.t("ffmpeg not found. GIF and HD merging require ffmpeg.", "未找到 ffmpeg，GIF 转换与高清合并需要 ffmpeg。"),
                    systemImage: "exclamationmark.triangle"
                )
                .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }

    private var urlInputCard: some View {
        HStack(spacing: 8) {
            TextField(
                l10n.t("Paste a YouTube, X, Bilibili or Telegram link", "粘贴 YouTube、X、Bilibili 或 Telegram 链接"),
                text: $urlInput
            )
            .textFieldStyle(.plain)
            .font(.body)
            .onSubmit { triggerProbe() }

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
            .buttonStyle(.bordered)

            Button {
                triggerProbe()
            } label: {
                Text(l10n.t("Fetch", "解析"))
                    .fontWeight(.semibold)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isProbing || urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }

    private var downloadsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(l10n.t("DOWNLOADS", "下载列表"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if engine.jobs.contains(where: { !$0.status.isActive }) {
                    Button(l10n.t("Clear finished", "清除已完成")) {
                        engine.clearFinished()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 8)

            if engine.jobs.isEmpty {
                Text(l10n.t("Your downloads will show up here.", "你的下载任务将显示在这里。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(24)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5]))
                            .foregroundStyle(.separator)
                    )
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(engine.jobs) { job in
                        DownloadRowView(job: job)
                    }
                }
            }
        }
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

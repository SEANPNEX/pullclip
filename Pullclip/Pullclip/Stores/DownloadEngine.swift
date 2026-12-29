import AppKit
import Foundation

@MainActor
@Observable
final class DownloadEngine {
    var status = EngineStatus()
    var jobs: [DownloadJob] = []
    var cookiesBrowser: BrowserCookies {
        didSet {
            UserDefaults.standard.set(cookiesBrowser.rawValue, forKey: "pullclip.cookies")
        }
    }
    var isUpdatingYtDlp = false
    var toastMessage: String?

    private var activeTasks: [String: Task<Void, Never>] = [:]
    private var activeProcesses: [String: Process] = [:]
    private var jobRequests: [String: DownloadRequest] = [:]
    private var directGifURLs: Set<String> = []
    private let maxParallel = 2
    private var runningCount = 0
    private var waitingQueue: [() -> Void] = []

    init() {
        let savedCookie = UserDefaults.standard.string(forKey: "pullclip.cookies") ?? ""
        self.cookiesBrowser = BrowserCookies(rawValue: savedCookie) ?? .off
        if let savedDir = UserDefaults.standard.string(forKey: "pullclip.outputDir"), !savedDir.isEmpty {
            self.status.outputDir = URL(fileURLWithPath: savedDir, isDirectory: true)
        } else {
            self.status.outputDir = URLClassifier.defaultOutputDir()
        }
        try? FileManager.default.createDirectory(at: status.outputDir, withIntermediateDirectories: true)
        Task { await refreshTools() }
    }

    func refreshTools() async {
        let ffmpeg = ToolLocator.findTool("ffmpeg")
        let ytdlp = ToolLocator.findTool("yt-dlp")
        let js = ToolLocator.detectJSRuntime()
        let ver: String? = if let ytdlp { await ToolLocator.probeYtDlpVersion(at: ytdlp) } else { nil }
        status.ffmpegPath = ffmpeg
        status.hasFfmpeg = ffmpeg != nil
        status.ytDlpPath = ytdlp
        status.hasYtDlp = ytdlp != nil
        status.ytDlpVersion = ver
        status.jsRuntimeName = js?.0
        status.jsRuntimePath = js?.1
    }

    func updateYtDlp() async {
        guard !isUpdatingYtDlp else { return }
        isUpdatingYtDlp = true
        defer { isUpdatingYtDlp = false }
        do {
            _ = try await ToolLocator.updateYtDlpBinary()
            await refreshTools()
            showToast(LocalizationStore.shared.t("yt-dlp updated", "yt-dlp 已更新"))
        } catch {
            showToast(URLClassifier.cleanError(error.localizedDescription))
        }
    }

    func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = status.outputDir
        if panel.runModal() == .OK, let url = panel.url {
            status.outputDir = url
            UserDefaults.standard.set(url.path, forKey: "pullclip.outputDir")
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    func openOutputFolder() {
        NSWorkspace.shared.open(status.outputDir)
    }

    func openJobFile(_ job: DownloadJob) {
        guard let path = job.outputPath else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    func revealJobFile(_ job: DownloadJob) {
        guard let path = job.outputPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func showToast(_ message: String) {
        toastMessage = message
        Task {
            try? await Task.sleep(for: .seconds(3.5))
            if toastMessage == message {
                toastMessage = nil
            }
        }
    }

    // MARK: - Probe

    func probe(text: String) async throws -> ProbeResult {
        guard let url = URLClassifier.extractURL(from: text) else {
            throw PullclipError.invalidLink
        }
        let site = URLClassifier.classifySite(url)

        if site == .telegram {
            let (parsed, items) = try await TelegramExtractor.fetchTelegramPost(url: url)
            return ProbeResult(url: parsed.canonicalURL, site: .telegram, items: items)
        }

        if URLClassifier.isDirectGifURL(url) {
            directGifURLs.insert(url)
            let name = URL(string: url)?.deletingPathExtension().lastPathComponent ?? "GIF"
            let item = MediaItem(
                title: name.isEmpty ? "GIF" : name,
                thumbnail: url,
                gifOk: true,
                nativeGif: true,
                gifKind: .file
            )
            return ProbeResult(url: url, site: site, items: [item])
        }

        guard let ytDlpPath = status.ytDlpPath else {
            throw PullclipError.missingYtDlp
        }

        var args = [
            "--dump-single-json",
            "--no-warnings",
            "--no-playlist",
            "--playlist-end", "10",
            "--socket-timeout", "20",
        ]
        if let jsName = status.jsRuntimeName, let jsPath = status.jsRuntimePath {
            args.append(contentsOf: ["--js-runtimes", "\(jsName):\(jsPath)"])
        }
        if cookiesBrowser != .off {
            args.append(contentsOf: ["--cookies-from-browser", cookiesBrowser.rawValue])
        }
        args.append(url)

        let (code, stdout, stderr) = try await runProcessCapture(executable: ytDlpPath, arguments: args)
        guard code == 0, let data = stdout.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let errText = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw PullclipError.downloadFailed(URLClassifier.cleanError(errText.isEmpty ? "Failed to fetch link." : errText))
        }

        let entries: [[String: Any]]
        if (json["_type"] as? String) == "playlist", let rawEntries = json["entries"] as? [[String: Any]] {
            entries = rawEntries
        } else {
            entries = [json]
        }
        guard !entries.isEmpty else {
            throw PullclipError.downloadFailed("No video found at that link.")
        }
        let items = entries.map { URLClassifier.summarizeYtDlpInfo($0, site: site) }
        return ProbeResult(url: url, site: site, items: items)
    }

    // MARK: - Jobs

    func enqueue(_ req: DownloadRequest) throws {
        let isDirectGif = req.mode == .gif && (req.isDirectGif || URLClassifier.isDirectGifURL(req.url) || directGifURLs.contains(req.url))
        if req.mode == .gif && !isDirectGif && !status.hasFfmpeg {
            throw PullclipError.missingFfmpeg("GIF conversion needs ffmpeg installed.")
        }
        let range: (Double?, Double?) = if req.mode == .gif && !isDirectGif {
            try URLClassifier.clampRange(start: req.start, end: req.end, duration: req.duration)
        } else {
            (nil, nil)
        }

        let job = DownloadJob(
            id: String(UUID().uuidString.prefix(10)).lowercased(),
            url: req.url,
            site: req.site,
            title: req.title.isEmpty ? req.url : req.title,
            thumbnail: req.thumbnail,
            mode: req.mode,
            quality: req.quality,
            itemIndex: max(0, req.itemIndex),
            fps: URLClassifier.gifFps.contains(req.fps) ? req.fps : 15,
            width: URLClassifier.gifWidths.contains(req.width) ? req.width : 480,
            start: range.0,
            end: range.1,
            status: .queued,
            progress: 0,
            speedBytesPerSec: nil,
            etaSeconds: nil,
            files: [],
            fileSizeBytes: nil,
            outputPath: nil,
            error: nil,
            duration: req.duration,
            createdAt: Date(),
            isDirectGif: isDirectGif
        )
        jobs.insert(job, at: 0)
        let jobID = job.id
        jobRequests[jobID] = req

        let task = Task { [weak self] in
            guard let self else { return }
            await self.acquireSlot()
            defer {
                self.releaseSlot()
                self.activeTasks.removeValue(forKey: jobID)
                self.activeProcesses.removeValue(forKey: jobID)
            }
            await self.executeJob(id: jobID, request: req)
        }
        activeTasks[jobID] = task
    }

    func cancelJob(id: String) {
        activeProcesses[id]?.terminate()
        activeTasks[id]?.cancel()
        updateJob(id) { job in
            if job.status.isActive {
                job.status = .cancelled
                job.speedBytesPerSec = nil
                job.etaSeconds = nil
            }
        }
    }

    func retryJob(id: String) {
        guard let req = jobRequests[id] else { return }
        jobs.removeAll { $0.id == id && !$0.status.isActive }
        jobRequests.removeValue(forKey: id)
        do {
            try enqueue(req)
            showToast(LocalizationStore.shared.t("Retrying download", "正在重试下载"))
        } catch {
            showToast(URLClassifier.cleanError(error.localizedDescription))
        }
    }

    func removeJob(id: String) {
        jobs.removeAll { $0.id == id && !$0.status.isActive }
        jobRequests.removeValue(forKey: id)
    }

    func clearFinished() {
        let inactiveIDs = Set(jobs.filter { !$0.status.isActive }.map(\.id))
        jobs.removeAll { !$0.status.isActive }
        for id in inactiveIDs {
            jobRequests.removeValue(forKey: id)
        }
    }

    // MARK: - Execution

    private func executeJob(id: String, request: DownloadRequest) async {
        let outDir = status.outputDir
        let partDir = outDir.appendingPathComponent(".partial-\(id)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: partDir) }

        do {
            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: partDir, withIntermediateDirectories: true)

            let finalFile: URL
            if request.isDirectGif || URLClassifier.isDirectGifURL(request.url) {
                finalFile = try await downloadDirectGif(jobID: id, url: request.url, title: request.title, partDir: partDir, outDir: outDir)
            } else if request.site == .telegram {
                let raw = try await downloadTelegram(jobID: id, request: request, partDir: partDir, outDir: outDir)
                if request.mode == .gif {
                    finalFile = try await convertToGif(jobID: id, src: raw, partDir: partDir, outDir: outDir)
                } else {
                    finalFile = raw
                }
            } else {
                let raw = try await downloadWithYtDlp(jobID: id, request: request, partDir: partDir, outDir: outDir)
                if request.mode == .gif {
                    finalFile = try await convertToGif(jobID: id, src: raw, partDir: partDir, outDir: outDir)
                } else {
                    finalFile = raw
                }
            }

            let attrs = try? FileManager.default.attributesOfItem(atPath: finalFile.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value
            updateJob(id) { job in
                job.files = [finalFile.lastPathComponent]
                job.outputPath = finalFile.path
                job.fileSizeBytes = size
                job.progress = 100
                job.speedBytesPerSec = nil
                job.etaSeconds = nil
                job.status = .done
            }
        } catch is CancellationError {
            updateJob(id) { $0.status = .cancelled }
        } catch {
            updateJob(id) { job in
                if job.status != .cancelled {
                    job.status = .error
                    job.error = URLClassifier.cleanError(error.localizedDescription)
                }
                job.speedBytesPerSec = nil
                job.etaSeconds = nil
            }
        }
    }

    private func downloadDirectGif(jobID: String, url: String, title: String, partDir: URL, outDir: URL) async throws -> URL {
        updateJob(jobID) { $0.status = .downloading }
        guard let target = URL(string: url) else { throw PullclipError.invalidLink }
        var req = URLRequest(url: target)
        req.setValue(URLClassifier.httpUserAgent, forHTTPHeaderField: "User-Agent")
        let (tmp, _) = try await URLSession.shared.download(for: req)
        try Task.checkCancellation()
        let filename = URLClassifier.sanitizeFilename(title, ext: ".gif", defaultName: "animation")
        let dest = URLClassifier.uniqueURL(in: outDir, filename: filename)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    private func downloadTelegram(jobID: String, request: DownloadRequest, partDir: URL, outDir: URL) async throws -> URL {
        updateJob(jobID) { $0.status = .starting }
        let (parsed, items) = try await TelegramExtractor.fetchTelegramPost(url: request.url)
        let idx = min(max(0, request.itemIndex), items.count - 1)
        let item = items[idx]
        guard let mediaURLStr = item.mediaURL, let mediaURL = URL(string: mediaURLStr) else {
            throw PullclipError.telegramError("Missing media stream URL.")
        }
        updateJob(jobID) {
            $0.status = .downloading
            $0.title = item.title
            $0.duration = item.duration
        }
        var urlReq = URLRequest(url: mediaURL)
        urlReq.setValue(URLClassifier.httpUserAgent, forHTTPHeaderField: "User-Agent")
        let (tmp, _) = try await URLSession.shared.download(for: urlReq)
        try Task.checkCancellation()
        let ext = item.mediaExt ?? "mp4"
        let partFile = partDir.appendingPathComponent("media.\(ext)")
        try FileManager.default.moveItem(at: tmp, to: partFile)

        let tag = "[tg-\(parsed.channel)-\(item.id)]"
        let stem = item.title.isEmpty ? tag : "\(item.title.prefix(80)) \(tag)"

        if request.mode == .audio, let ffmpeg = status.ffmpegPath {
            updateJob(jobID) { $0.status = .processing }
            let audioOut = partDir.appendingPathComponent("audio.m4a")
            let cmd = [ffmpeg, "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
                       "-i", partFile.path, "-vn", "-c:a", "aac", "-b:a", "160k", audioOut.path]
            let (code, _, err) = try await runProcessCapture(executable: ffmpeg, arguments: Array(cmd.dropFirst()), jobID: jobID)
            guard code == 0, FileManager.default.fileExists(atPath: audioOut.path) else {
                throw PullclipError.downloadFailed("Audio extraction failed: \(err)")
            }
            let filename = URLClassifier.sanitizeFilename(stem, ext: ".m4a", defaultName: tag, maxLen: 160)
            let dest = URLClassifier.uniqueURL(in: outDir, filename: filename)
            try FileManager.default.moveItem(at: audioOut, to: dest)
            return dest
        }

        let filename = URLClassifier.sanitizeFilename(stem, ext: ".\(ext)", defaultName: tag, maxLen: 160)
        if request.mode == .gif {
            let staged = partDir.appendingPathComponent(filename)
            try FileManager.default.moveItem(at: partFile, to: staged)
            return staged
        }
        let dest = URLClassifier.uniqueURL(in: outDir, filename: filename)
        try FileManager.default.moveItem(at: partFile, to: dest)
        return dest
    }

    private func downloadWithYtDlp(jobID: String, request: DownloadRequest, partDir: URL, outDir: URL) async throws -> URL {
        guard let ytDlpPath = status.ytDlpPath else {
            throw PullclipError.missingYtDlp
        }
        updateJob(jobID) { $0.status = .starting }
        let opts = URLClassifier.formatOptions(mode: request.mode, quality: request.quality, hasFfmpeg: status.hasFfmpeg)
        let targetDir = request.mode == .gif ? partDir : outDir

        var args = [
            "--no-warnings",
            "--no-playlist",
            "--playlist-items", "\(request.itemIndex + 1)",
            "--windows-filenames",
            "--concurrent-fragments", "4",
            "--socket-timeout", "20",
            "--retries", "3",
            "--newline",
            "--progress-template", "download:PULLCLIP|%(progress._percent_str)s|%(progress.speed)s|%(progress.eta)s",
            "--print", "after_move:PULLCLIP_FILE|%(filepath)s",
            "-f", opts.format,
            "-S", opts.formatSort.joined(separator: ","),
            "-P", "home:\(targetDir.path)",
            "-P", "temp:\(partDir.path)",
            "-o", "%(title).80B [%(id)s].%(ext)s",
        ]
        if let mergeFmt = opts.mergeOutputFormat {
            args.append(contentsOf: ["--merge-output-format", mergeFmt])
        }
        if request.mode == .audio && status.hasFfmpeg {
            args.append(contentsOf: ["-x", "--audio-format", "m4a"])
        }
        if let ffmpeg = status.ffmpegPath {
            args.append(contentsOf: ["--ffmpeg-location", ffmpeg])
        }
        if let jsName = status.jsRuntimeName, let jsPath = status.jsRuntimePath {
            args.append(contentsOf: ["--js-runtimes", "\(jsName):\(jsPath)"])
        }
        if request.cookiesBrowser != .off {
            args.append(contentsOf: ["--cookies-from-browser", request.cookiesBrowser.rawValue])
        }
        args.append(request.url)

        var resolvedFile: String?
        let (code, stderr) = try await runProcessStreaming(executable: ytDlpPath, arguments: args, jobID: jobID) { line in
            if line.hasPrefix("PULLCLIP|") {
                let parts = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                if parts.count >= 4 {
                    let pct = Double(parts[1].replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)) ?? 0
                    let spd = Double(parts[2].trimmingCharacters(in: .whitespaces))
                    let eta = Int(Double(parts[3].trimmingCharacters(in: .whitespaces)) ?? -1)
                    Task { @MainActor in
                        self.updateJob(jobID) { job in
                            job.status = .downloading
                            job.progress = min(99, max(0, pct))
                            job.speedBytesPerSec = spd
                            job.etaSeconds = eta >= 0 ? eta : nil
                        }
                    }
                }
            } else if line.hasPrefix("PULLCLIP_FILE|") {
                resolvedFile = String(line.dropFirst("PULLCLIP_FILE|".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if line.contains("[Merger]") || line.contains("[ExtractAudio]") {
                Task { @MainActor in
                    self.updateJob(jobID) { $0.status = .processing }
                }
            }
        }

        guard code == 0 else {
            throw PullclipError.downloadFailed(stderr.isEmpty ? "yt-dlp exited with code \(code)" : stderr)
        }
        guard let resolvedFile, FileManager.default.fileExists(atPath: resolvedFile) else {
            throw PullclipError.downloadFailed("Download finished but the output file was not found.")
        }
        return URL(fileURLWithPath: resolvedFile)
    }

    private func convertToGif(jobID: String, src: URL, partDir: URL, outDir: URL) async throws -> URL {
        guard let ffmpeg = status.ffmpegPath else {
            throw PullclipError.missingFfmpeg("GIF conversion needs ffmpeg installed.")
        }
        let job = jobs.first { $0.id == jobID }
        let start = job?.start
        let end = job?.end
        let fps = job?.fps ?? 15
        let width = job?.width ?? 480
        let totalDur: Double = {
            let s = start ?? 0
            if let e = end { return max(0.1, e - s) }
            if let d = job?.duration, d > 0 { return max(0.1, d - s) }
            return 10.0
        }()

        updateJob(jobID) {
            $0.status = .converting
            $0.progress = 0
            $0.speedBytesPerSec = nil
            $0.etaSeconds = nil
        }

        let tmpDst = partDir.appendingPathComponent("out.gif")
        let cmd = try URLClassifier.gifCommand(
            ffmpeg: ffmpeg,
            src: src.path,
            dst: tmpDst.path,
            fps: fps,
            size: width,
            start: start,
            end: end
        )
        let (code, stderr) = try await runProcessStreaming(executable: ffmpeg, arguments: Array(cmd.dropFirst()), jobID: jobID) { line in
            if line.hasPrefix("out_time_us="),
               let us = Double(line.dropFirst("out_time_us=".count).trimmingCharacters(in: .whitespaces)) {
                let pct = min(99, max(0, (us / 1_000_000.0) / totalDur * 100.0))
                Task { @MainActor in
                    self.updateJob(jobID) { $0.progress = pct }
                }
            }
        }
        try? FileManager.default.removeItem(at: src)
        guard code == 0, FileManager.default.fileExists(atPath: tmpDst.path) else {
            throw PullclipError.downloadFailed("GIF conversion failed: \(stderr)")
        }
        let gifName = src.deletingPathExtension().lastPathComponent + ".gif"
        let dest = URLClassifier.uniqueURL(in: outDir, filename: gifName)
        try FileManager.default.moveItem(at: tmpDst, to: dest)
        return dest
    }

    // MARK: - Process & Concurrency Helpers

    private func updateJob(_ id: String, mutate: (inout DownloadJob) -> Void) {
        guard let idx = jobs.firstIndex(where: { $0.id == id }) else { return }
        mutate(&jobs[idx])
    }

    private func acquireSlot() async {
        if runningCount < maxParallel {
            runningCount += 1
            return
        }
        await withCheckedContinuation { continuation in
            waitingQueue.append { continuation.resume() }
        }
    }

    private func releaseSlot() {
        if !waitingQueue.isEmpty {
            let next = waitingQueue.removeFirst()
            next()
        } else {
            runningCount = max(0, runningCount - 1)
        }
    }

    private func runProcessCapture(executable: String, arguments: [String], jobID: String? = nil) async throws -> (Int32, String, String) {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                if let jobID {
                    Task { @MainActor in self.activeProcesses[jobID] = proc }
                }
                do {
                    try proc.run()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    continuation.resume(returning: (
                        proc.terminationStatus,
                        String(decoding: outData, as: UTF8.self),
                        String(decoding: errData, as: UTF8.self)
                    ))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func runProcessStreaming(
        executable: String,
        arguments: [String],
        jobID: String,
        onLine: @escaping @Sendable (String) -> Void
    ) async throws -> (Int32, String) {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                Task { @MainActor in self.activeProcesses[jobID] = proc }

                var buffer = Data()
                outPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else { return }
                    buffer.append(chunk)
                    while let newlineIdx = buffer.firstIndex(of: 0x0A) {
                        let lineData = buffer.subdata(in: 0..<newlineIdx)
                        buffer.removeSubrange(0...newlineIdx)
                        let line = String(decoding: lineData, as: UTF8.self)
                        onLine(line)
                    }
                }

                do {
                    try proc.run()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    if !buffer.isEmpty {
                        onLine(String(decoding: buffer, as: UTF8.self))
                    }
                    continuation.resume(returning: (
                        proc.terminationStatus,
                        String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    ))
                } catch {
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

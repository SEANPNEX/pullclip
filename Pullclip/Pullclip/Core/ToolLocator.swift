import Foundation

enum ToolLocator {
    static var appSupportBinDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Pullclip", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
    }

    static func findTool(_ name: String) -> String? {
        let fm = FileManager.default
        var candidates: [String] = [
            appSupportBinDir.appendingPathComponent(name).path,
        ]
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("bin/\(name)").path)
            candidates.append(resURL.appendingPathComponent(name).path)
        }
        // Standard macOS + Homebrew + nvm paths (Finder-launched apps lack shell PATH)
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
        ])
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                candidates.append("\(dir)/\(name)")
            }
        }
        for path in candidates {
            if fm.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    static func detectJSRuntime() -> (String, String)? {
        for name in ["deno", "node", "bun"] {
            if let path = findTool(name) {
                return (name, path)
            }
        }
        return nil
    }

    static func probeYtDlpVersion(at path: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: path)
                proc.arguments = ["--version"]
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = FileHandle.nullDevice
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    let ver = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(returning: ver.isEmpty ? nil : ver)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    /// Downloads the latest standalone `yt-dlp_macos` binary from GitHub Releases into Application Support.
    static func updateYtDlpBinary() async throws -> String {
        let url = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos")!
        let (tmpURL, response) = try await URLSession.shared.download(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PullclipError.downloadFailed("Failed to download yt-dlp update.")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: appSupportBinDir, withIntermediateDirectories: true)
        let dest = appSupportBinDir.appendingPathComponent("yt-dlp")
        if fm.fileExists(atPath: dest.path) {
            try fm.removeItem(at: dest)
        }
        try fm.moveItem(at: tmpURL, to: dest)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
        return dest.path
    }
}

import Foundation
import CryptoKit
import AppKit

// MARK: - Release Info

public struct AppReleaseInfo: Equatable, Sendable, Identifiable {
    public var id: String { tagName }
    public let tagName: String
    public let version: String
    public let releaseNotes: String
    public let publishedAt: String
    public let htmlURL: URL
    public let dmgURL: URL?
    public let dmgName: String?
    public let dmgSizeBytes: Int64
    public let checksumsURL: URL?

    public init(
        tagName: String,
        version: String,
        releaseNotes: String,
        publishedAt: String,
        htmlURL: URL,
        dmgURL: URL?,
        dmgName: String?,
        dmgSizeBytes: Int64 = 0,
        checksumsURL: URL? = nil
    ) {
        self.tagName = tagName
        self.version = version
        self.releaseNotes = releaseNotes
        self.publishedAt = publishedAt
        self.htmlURL = htmlURL
        self.dmgURL = dmgURL
        self.dmgName = dmgName
        self.dmgSizeBytes = dmgSizeBytes
        self.checksumsURL = checksumsURL
    }
}

public enum UpdateServiceError: LocalizedError, Sendable {
    case invalidResponse(Int)
    case missingDMGAsset
    case checksumMismatch(expected: String, actual: String)
    case mountFailed(String)
    case appNotFoundInDMG
    case signatureInvalid(String)
    case installFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse(let code):
            return "GitHub Releases returned HTTP \(code)."
        case .missingDMGAsset:
            return "No macOS .dmg installer was attached to this release."
        case .checksumMismatch(let expected, let actual):
            return "SHA-256 verification failed (expected \(expected.prefix(12))…, got \(actual.prefix(12))…)."
        case .mountFailed(let detail):
            return "Failed to mount update DMG: \(detail)"
        case .appNotFoundInDMG:
            return "WiperFlow.app was not found inside the downloaded DMG."
        case .signatureInvalid(let detail):
            return "Update signature check failed: \(detail)"
        case .installFailed(let detail):
            return "Failed to install update: \(detail)"
        }
    }
}

// MARK: - UpdateService

/// Checks GitHub Releases for newer WiperFlow builds, verifies SHA-256 checksums via CryptoKit,
/// mounts the downloaded DMG, verifies codesign integrity, and atomically swaps + relaunches the app.
public enum UpdateService {
    public static let repoSlug = "Mehardeep-Singh-GG/wiperflow"
    public static let fallbackVersion = "1.1.0"

    public static var currentVersion: String {
        if let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return v
        }
        return fallbackVersion
    }

    public static var releasesPageURL: URL {
        URL(string: "https://github.com/\(repoSlug)/releases")!
    }

    // MARK: - Pure Helpers

    public static func normalizeVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        if let dash = s.firstIndex(of: "-") {
            s = String(s[..<dash])
        }
        return s
    }

    /// Returns `true` when `candidate` is strictly newer than `current` using numeric SemVer segments.
    public static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = normalizeVersion(candidate).split(separator: ".").map { Int($0) ?? 0 }
        let b = normalizeVersion(current).split(separator: ".").map { Int($0) ?? 0 }
        let maxLen = max(a.count, b.count)
        for i in 0..<maxLen {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }

    /// Parses a SHA-256 digest matching `fileName` from a `checksums.txt` (`sha256sum`) payload.
    public static func parseChecksum(for fileName: String, from checksumsText: String) -> String? {
        let target = fileName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return nil }
        for rawLine in checksumsText.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2 else { continue }
            let hash = String(parts[0]).lowercased()
            let name = String(parts[1]).replacingOccurrences(of: "*", with: "").lowercased()
            let baseName = URL(fileURLWithPath: name).lastPathComponent.lowercased()
            guard hash.count == 64, hash.allSatisfy({ $0.isHexDigit }) else { continue }
            if name == target || baseName == target {
                return hash
            }
        }
        return nil
    }

    // MARK: - GitHub Release Check

    public static func checkLatestRelease() async throws -> AppReleaseInfo? {
        let url = URL(string: "https://api.github.com/repos/\(repoSlug)/releases/latest")!
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 15
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("WiperFlow-Updater/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 {
            return nil
        }
        guard code == 200 else {
            throw UpdateServiceError.invalidResponse(code)
        }

        struct GHAsset: Decodable {
            let name: String
            let size: Int64
            let browser_download_url: String
        }
        struct GHRelease: Decodable {
            let tag_name: String
            let body: String?
            let published_at: String?
            let html_url: String
            let draft: Bool?
            let prerelease: Bool?
            let assets: [GHAsset]
        }

        let rel = try JSONDecoder().decode(GHRelease.self, from: data)
        if rel.draft == true || rel.prerelease == true {
            return nil
        }

        let dmgAsset = rel.assets.first(where: { $0.name.lowercased().hasSuffix("arm64.dmg") })
            ?? rel.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") })
        let checksumsAsset = rel.assets.first(where: { $0.name.lowercased().contains("checksum") })

        return AppReleaseInfo(
            tagName: rel.tag_name,
            version: normalizeVersion(rel.tag_name),
            releaseNotes: (rel.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            publishedAt: rel.published_at ?? "",
            htmlURL: URL(string: rel.html_url) ?? releasesPageURL,
            dmgURL: dmgAsset.flatMap { URL(string: $0.browser_download_url) },
            dmgName: dmgAsset?.name,
            dmgSizeBytes: dmgAsset?.size ?? 0,
            checksumsURL: checksumsAsset.flatMap { URL(string: $0.browser_download_url) }
        )
    }

    // MARK: - Download, Verify & Atomic Install

    public static func downloadAndInstall(
        _ release: AppReleaseInfo,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard let dmgURL = release.dmgURL, let dmgName = release.dmgName else {
            throw UpdateServiceError.missingDMGAsset
        }

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wiperflow-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let dmgPath = tmpDir.appendingPathComponent(dmgName)

        // 1. Download DMG with progress updates
        var req = URLRequest(url: dmgURL)
        req.timeoutInterval = 300
        req.setValue("WiperFlow-Updater/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (asyncBytes, resp) = try await URLSession.shared.bytes(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw UpdateServiceError.invalidResponse(code)
        }

        let expectedBytes = resp.expectedContentLength > 0 ? resp.expectedContentLength : release.dmgSizeBytes
        FileManager.default.createFile(atPath: dmgPath.path, contents: nil)
        let handle = try FileHandle(forWritingTo: dmgPath)
        defer { try? handle.close() }

        var buffer = Data()
        buffer.reserveCapacity(65_536)
        var received: Int64 = 0
        for try await byte in asyncBytes {
            buffer.append(byte)
            if buffer.count >= 65_536 {
                handle.write(buffer)
                received += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if expectedBytes > 0 {
                    onProgress(min(0.85, Double(received) / Double(expectedBytes) * 0.85))
                }
            }
        }
        if !buffer.isEmpty {
            handle.write(buffer)
            received += Int64(buffer.count)
        }
        try handle.close()
        onProgress(0.88)

        // 2. Verify SHA-256 checksum if checksums.txt is provided on the release
        if let checksumsURL = release.checksumsURL {
            let (csData, csResp) = try await URLSession.shared.data(from: checksumsURL)
            if (csResp as? HTTPURLResponse)?.statusCode == 200,
               let csText = String(data: csData, encoding: .utf8),
               let expectedHash = parseChecksum(for: dmgName, from: csText) {
                let fileData = try Data(contentsOf: dmgPath)
                let digest = SHA256.hash(data: fileData)
                let actualHash = digest.map { String(format: "%02x", $0) }.joined()
                guard actualHash.lowercased() == expectedHash.lowercased() else {
                    try? FileManager.default.removeItem(at: tmpDir)
                    throw UpdateServiceError.checksumMismatch(expected: expectedHash, actual: actualHash)
                }
            }
        }
        onProgress(0.92)

        // 3. Mount DMG read-only
        let mountDir = tmpDir.appendingPathComponent("mount", isDirectory: true)
        try FileManager.default.createDirectory(at: mountDir, withIntermediateDirectories: true)
        let attach = runCommand("/usr/bin/hdiutil", ["attach", dmgPath.path, "-nobrowse", "-readonly", "-mountpoint", mountDir.path])
        guard attach.exitCode == 0 else {
            try? FileManager.default.removeItem(at: tmpDir)
            throw UpdateServiceError.mountFailed(attach.stderr)
        }

        let mountedApp = mountDir.appendingPathComponent("WiperFlow.app")
        guard FileManager.default.fileExists(atPath: mountedApp.path) else {
            _ = runCommand("/usr/bin/hdiutil", ["detach", mountDir.path, "-quiet"])
            try? FileManager.default.removeItem(at: tmpDir)
            throw UpdateServiceError.appNotFoundInDMG
        }

        // 4. Verify codesign structure (accepts ad-hoc or Developer ID signed bundles)
        let verify = runCommand("/usr/bin/codesign", ["--verify", "--deep", mountedApp.path])
        if verify.exitCode != 0 {
            _ = runCommand("/usr/bin/hdiutil", ["detach", mountDir.path, "-quiet"])
            try? FileManager.default.removeItem(at: tmpDir)
            throw UpdateServiceError.signatureInvalid(verify.stderr)
        }
        onProgress(0.96)

        // 5. Stage new app next to installed target bundle
        let targetApp: URL = {
            if Bundle.main.bundleURL.pathExtension == "app",
               FileManager.default.isWritableFile(atPath: Bundle.main.bundleURL.deletingLastPathComponent().path) {
                return Bundle.main.bundleURL
            }
            return URL(fileURLWithPath: "/Applications/WiperFlow.app")
        }()
        let stagedApp = tmpDir.appendingPathComponent("WiperFlow-staged.app")
        let ditto = runCommand("/usr/bin/ditto", [mountedApp.path, stagedApp.path])
        _ = runCommand("/usr/bin/hdiutil", ["detach", mountDir.path, "-quiet"])
        guard ditto.exitCode == 0 else {
            try? FileManager.default.removeItem(at: tmpDir)
            throw UpdateServiceError.installFailed(ditto.stderr)
        }

        // 6. Write detached atomic swapper script, launch it, and exit cleanly
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let backupApp = tmpDir.appendingPathComponent("WiperFlow-old.app")
        let swapScript = tmpDir.appendingPathComponent("swap.sh")
        let scriptBody = """
        #!/bin/sh
        set -e
        while kill -0 \(currentPID) 2>/dev/null; do
          sleep 0.15
        done
        if [ -d "\(targetApp.path)" ]; then
          mv "\(targetApp.path)" "\(backupApp.path)"
        fi
        if mv "\(stagedApp.path)" "\(targetApp.path)"; then
          xattr -dr com.apple.quarantine "\(targetApp.path)" 2>/dev/null || true
          open -a "\(targetApp.path)"
          rm -rf "\(tmpDir.path)"
        else
          if [ -d "\(backupApp.path)" ]; then
            mv "\(backupApp.path)" "\(targetApp.path)"
          fi
          open -a "\(targetApp.path)"
        fi
        """
        try scriptBody.write(to: swapScript, atomically: true, encoding: .utf8)
        _ = runCommand("/bin/chmod", ["+x", swapScript.path])
        onProgress(1.0)

        let swapProc = Process()
        swapProc.executableURL = URL(fileURLWithPath: "/bin/sh")
        swapProc.arguments = [swapScript.path]
        swapProc.standardOutput = FileHandle.nullDevice
        swapProc.standardError = FileHandle.nullDevice
        try swapProc.run()

        await MainActor.run {
            NSApp.terminate(nil)
        }
    }

    private static func runCommand(_ executable: String, _ arguments: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return (-1, "", error.localizedDescription)
        }
        let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (proc.terminationStatus, out, err.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

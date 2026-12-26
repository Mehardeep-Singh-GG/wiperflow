import Foundation

/// Lightweight metadata-only diagnostic logger written to ~/Library/Logs/WiperFlow.log.
/// Never logs user speech, transcripts, clipboard data, or API keys.
public enum DiagnosticLog {
    private static let queue = DispatchQueue(label: "com.wiperflow.diaglog", qos: .utility)
    private static let maxBytes: UInt64 = 256 * 1024

    public static var logURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/Logs/WiperFlow.log")
    }

    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    public static func write(_ message: String) {
        let line = "[\(formatter.string(from: Date()))] \(message)\n"
        queue.async {
            let url = logURL
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

            if let attrs = try? fm.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? UInt64,
               size > maxBytes {
                try? "".write(to: url, atomically: true, encoding: .utf8)
            }

            guard let data = line.data(using: .utf8) else { return }
            if fm.fileExists(atPath: url.path),
               let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}

import Foundation

/// Append-only JSONL event log used as acceptance evidence.
/// The acceptance harness tails this file to assert what the app observed and did.
final class EventLog {
    static let shared = EventLog()

    private let queue = DispatchQueue(label: "com.downloadflow.eventlog")
    private var handle: FileHandle?
    private var logURL: URL?
    private let iso: ISO8601DateFormatter

    private init() {
        iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    var currentLogPath: String? { logURL?.path }

    func configure(path: String) {
        queue.sync {
            guard handle == nil else { return }
            let url = URL(fileURLWithPath: path)
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: url.path) {
                fm.createFile(atPath: url.path, contents: nil)
            }
            if let h = try? FileHandle(forWritingTo: url) {
                _ = try? h.seekToEnd()
                handle = h
                logURL = url
            }
        }
    }

    func log(_ event: String, _ fields: [String: Any] = [:]) {
        let now = iso.string(from: Date())
        queue.async { [weak self] in
            guard let self else { return }
            var payload: [String: Any] = ["ts": now, "event": event]
            for (k, v) in fields { payload[k] = v }
            guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
                  var line = String(data: data, encoding: .utf8) else { return }
            line += "\n"
            if let h = self.handle, let d = line.data(using: .utf8) {
                try? h.write(contentsOf: d)
            }
            FileHandle.standardError.write(Data("[df] \(line)".utf8))
        }
    }
}

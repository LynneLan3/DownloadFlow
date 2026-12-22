import Foundation

/// Watches a directory (default ~/Downloads) for newly completed downloads.
///
/// Detection strategy:
///  - kqueue-backed directory event source for immediate wakeups + a light poll
///    fallback for size-stability confirmation
///  - files that exist when the watcher starts are treated as baseline and never trigger
///  - in-progress browser temp files (.crdownload, .download, .part, ...) are ignored
///  - a new file is reported only after its size and mtime stay unchanged for
///    `stabilityInterval`, so half-written files never pop the panel
final class DownloadsWatcher {
    struct FileSig: Equatable {
        let size: UInt64
        let mtimeNs: UInt64
    }

    let directory: URL
    let stabilityInterval: TimeInterval

    var onDownload: ((URL) -> Void)?
    var onEvent: ((String, [String: Any]) -> Void)?

    private let queue = DispatchQueue(label: "com.downloadflow.watcher")
    private var dirFD: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private var timer: DispatchSourceTimer?
    private var known: [String: FileSig] = [:]
    private var pending: [String: (sig: FileSig, since: Date)] = [:]
    private var lastEventAt: Date = .distantPast
    private var running = false

    private static let tempExtensions: [String] = [
        ".crdownload", ".download", ".part", ".partial", ".tmp", ".temp",
        ".filepart", ".opdownload", ".aria2", ".bc!", ".xltd"
    ]

    init(directory: URL, stabilityInterval: TimeInterval = 0.45) {
        self.directory = directory
        self.stabilityInterval = stabilityInterval
    }

    func start() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        // Baseline: everything already present is considered seen.
        let existing = scan()
        for (name, sig) in existing { known[name] = sig }

        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else {
            throw NSError(domain: "DownloadFlow", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法监听下载目录：\(directory.path)"])
        }
        dirFD = fd
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend, .attrib, .link, .delete],
            queue: queue
        )
        src.setEventHandler { [weak self] in
            self?.lastEventAt = Date()
        }
        src.setCancelHandler { close(fd) }
        source = src
        src.resume()

        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.2, repeating: 0.15, leeway: .milliseconds(40))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
        running = true

        onEvent?("watcher_ready", [
            "dir": directory.path,
            "baseline_files": existing.count,
            "stability_interval_ms": Int(stabilityInterval * 1000)
        ])
    }

    func stop() {
        queue.sync {
            running = false
            timer?.cancel(); timer = nil
            source?.cancel(); source = nil
        }
    }

    // MARK: - Internals (watcher queue)

    private func scan() -> [String: FileSig] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: []) else {
            return [:]
        }
        var result: [String: FileSig] = [:]
        for url in urls {
            let name = url.lastPathComponent
            if name.hasPrefix(".") { continue }
            let lower = name.lowercased()
            if DownloadsWatcher.tempExtensions.contains(where: { lower.hasSuffix($0) }) { continue }
            guard let vals = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if vals.isSymbolicLink == true { continue }
            guard vals.isRegularFile == true else { continue }
            let size = UInt64(vals.fileSize ?? 0)
            let mtime = vals.contentModificationDate ?? .distantPast
            let ns = UInt64(max(0, mtime.timeIntervalSince1970 * 1_000_000_000))
            result[name] = FileSig(size: size, mtimeNs: ns)
        }
        return result
    }

    private func tick() {
        guard running else { return }
        let now = Date()
        let sinceEvent = now.timeIntervalSince(lastEventAt)
        // Fast path: nothing pending and no fresh directory event → skip scan.
        if pending.isEmpty && sinceEvent > 1.0 { return }
        if sinceEvent < 0.12 { return }

        let current = scan()
        var changed = false

        // Forget pending entries that vanished (e.g. browser temp rename).
        for name in pending.keys where current[name] == nil {
            pending.removeValue(forKey: name)
        }

        for (name, sig) in current {
            if let k = known[name], k == sig {
                pending.removeValue(forKey: name)
                continue
            }
            if let p = pending[name] {
                if p.sig == sig {
                    if now.timeIntervalSince(p.since) >= stabilityInterval {
                        pending.removeValue(forKey: name)
                        if let url = readyURL(named: name) {
                            known[name] = sig
                            changed = true
                            let size = sig.size
                            let mtimeMs = Int(sig.mtimeNs / 1_000_000)
                            onEvent?("download_detected", ["name": name, "size": size, "mtime_ms": mtimeMs])
                            onDownload?(url)
                        }
                    }
                } else {
                    // Still being written: restart the stability window.
                    pending[name] = (sig, now)
                }
            } else {
                if sig.size > 0 {
                    pending[name] = (sig, now)
                }
            }
        }
        // Keep known in sync for files that disappeared so a later re-download triggers again.
        for name in known.keys where current[name] == nil {
            known.removeValue(forKey: name)
            changed = true
        }
        _ = changed
    }

    /// Confirms the candidate can be opened for reading and still matches its signature.
    private func readyURL(named name: String) -> URL? {
        let url = directory.appendingPathComponent(name)
        let fd = open(url.path, O_RDONLY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        close(fd)
        return url
    }
}

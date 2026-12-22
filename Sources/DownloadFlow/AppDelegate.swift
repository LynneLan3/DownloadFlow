import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var watcher: DownloadsWatcher!
    private var panelController: PanelController!
    private var signalSources: [DispatchSourceSignal] = []
    private var statusItem: NSStatusItem?
    private var watchURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Downloads", isDirectory: true)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let env = ProcessInfo.processInfo.environment
        let logPath = launchConfig.logPath
            ?? env["DOWNLOADFLOW_LOG"].flatMap { $0.isEmpty ? nil : $0 }
            ?? (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/DownloadFlow/events.jsonl")
        EventLog.shared.configure(path: logPath)

        let watchPath = launchConfig.watchDir
            ?? env["DOWNLOADFLOW_DOWNLOAD_DIR"].flatMap { $0.isEmpty ? nil : $0 }
            ?? (NSHomeDirectory() as NSString).appendingPathComponent("Downloads")
        let watchURL = URL(fileURLWithPath: watchPath, isDirectory: true)
        self.watchURL = watchURL

        panelController = PanelController()
        installStatusItem()

        var screenInfo: [[String: Double]] = []
        for s in NSScreen.screens {
            screenInfo.append(["x": s.frame.origin.x, "y": s.frame.origin.y, "w": s.frame.width, "h": s.frame.height])
        }
        EventLog.shared.log("app_start", [
            "pid": Int(getpid()),
            "version": "0.1.0",
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "watch_dir": watchURL.path,
            "log_path": logPath,
            "screens": screenInfo,
            "argv": CommandLine.arguments
        ])

        let stability = Double(launchConfig.stabilityMs ?? 450) / 1000.0
        watcher = DownloadsWatcher(directory: watchURL, stabilityInterval: stability)
        watcher.onEvent = { name, fields in
            EventLog.shared.log(name, fields)
        }
        watcher.onDownload = { [weak self] url in
            DispatchQueue.main.async { self?.handleDownload(url) }
        }
        do {
            try watcher.start()
        } catch {
            EventLog.shared.log("watcher_failed", ["error": "\(error)"])
        }

        installSignalHandlers()
    }

    func applicationWillTerminate(_ notification: Notification) {
        watcher?.stop()
    }

    /// Menu-bar entry so the LSUIElement app can be seen and quit without Activity Monitor.
    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            if let img = NSImage(systemSymbolName: "arrow.down.doc", accessibilityDescription: "DownloadFlow") {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "DF"
            }
            button.toolTip = L10n.t("DownloadFlow · 监听下载目录", "DownloadFlow · Watching your Downloads folder")
        }
        let menu = NSMenu()
        let info = NSMenuItem(title: L10n.t("DownloadFlow 0.1.0 · 正在监听下载目录", "DownloadFlow 0.1.0 · Watching Downloads"), action: nil, keyEquivalent: "")
        info.isEnabled = false
        menu.addItem(info)
        let openItem = NSMenuItem(title: L10n.t("在 Finder 中打开监听目录", "Reveal watched folder in Finder"), action: #selector(openWatchFolder), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: L10n.t("退出 DownloadFlow", "Quit DownloadFlow"), action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        item.menu = menu
        statusItem = item
    }

    @objc private func openWatchFolder() {
        NSWorkspace.shared.open(watchURL)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func installSignalHandlers() {
        let queue = DispatchQueue(label: "com.downloadflow.signal")
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: queue)
            src.setEventHandler {
                EventLog.shared.log("app_stop", ["signal": Int(sig)])
                usleep(120_000)
                exit(0)
            }
            src.resume()
            signalSources.append(src)
        }
    }

    private func frontAppInfo() -> [String: Any] {
        if let app = NSWorkspace.shared.frontmostApplication {
            return ["name": app.localizedName ?? "?", "pid": Int(app.processIdentifier),
                    "bundle": app.bundleIdentifier ?? ""]
        }
        return ["name": "?", "pid": -1, "bundle": ""]
    }

    private func handleDownload(_ url: URL) {
        let fm = FileManager.default
        let size = ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.uint64Value ?? 0
        let item = DownloadItem(url: url, size: size)
        let frontBefore = frontAppInfo()

        if item.isZipCandidate {
            do {
                let archive = try ZipArchive(url: url)
                item.archive = archive
                item.entries = archive.entries
                item.kind = .archive
                let base = url.deletingPathExtension().lastPathComponent
                    .replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
                let short = String(base.prefix(40))
                item.archiveID = "\(short)-\(UUID().uuidString.prefix(8))"
                let entryInfo: [[String: Any]] = archive.entries.map { e in
                    ["index": e.index, "path": e.path, "name": e.name, "size": Int(e.size),
                     "compressed": Int(e.compressedSize), "method": Int(e.method)]
                }
                EventLog.shared.log("download_processed", [
                    "name": item.name,
                    "size": Int(size),
                    "kind": "zip",
                    "entry_count": archive.entries.count,
                    "entries": entryInfo,
                    "archive_id": item.archiveID,
                    "source": url.path
                ])
            } catch {
                item.kind = .failedArchive("\(error)")
                EventLog.shared.log("download_processed", [
                    "name": item.name,
                    "size": Int(size),
                    "kind": "zip_rejected",
                    "error": "\(error)",
                    "source": url.path
                ])
            }
        } else {
            item.kind = .file
            EventLog.shared.log("download_processed", [
                "name": item.name,
                "size": Int(size),
                "kind": "file",
                "ext": item.ext,
                "source": url.path
            ])
        }

        panelController.present(item)
        let presentedAt = Date()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            var snapshot = self.panelController.stateSnapshot()
            snapshot["name"] = item.name
            snapshot["kind"] = { () -> String in
                switch item.kind {
                case .archive: return "zip"
                case .file: return "file"
                case .failedArchive: return "zip_rejected"
                }
            }()
            snapshot["frontmost_before"] = frontBefore
            snapshot["shown_delay_ms"] = Int(Date().timeIntervalSince(presentedAt) * 1000) + 350
            EventLog.shared.log("panel_shown", snapshot)
        }
    }
}

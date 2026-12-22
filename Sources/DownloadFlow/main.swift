import AppKit
import Foundation
import CryptoKit

// MARK: - CLI self test (no UI): parse + extract every ZIP fixture, print JSON

func runSelfTest(fixturesPath: String) -> Int32 {
    let fm = FileManager.default
    let fixtures = URL(fileURLWithPath: fixturesPath, isDirectory: true)
    let cacheBase = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("downloadflow-selftest-\(getpid())", isDirectory: true)
    try? fm.removeItem(at: cacheBase)

    let zips = ((try? fm.contentsOfDirectory(at: fixtures, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.pathExtension.lowercased() == "zip" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

    var results: [[String: Any]] = []
    for zip in zips {
        do {
            let archive = try ZipArchive(url: zip)
            let dest = cacheBase.appendingPathComponent(zip.deletingPathExtension().lastPathComponent, isDirectory: true)
            var files: [[String: Any]] = []
            for e in archive.entries {
                let r = try archive.extract(entry: e, to: dest)
                let bytes = (try? Data(contentsOf: r.url)) ?? Data()
                let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                files.append(["path": e.path, "name": e.name, "dir": e.directory,
                              "size": Int(r.bytes), "sha256": digest, "extracted": r.url.path])
                // Confirm extraction stayed inside the cache directory.
                let rootPath = dest.standardizedFileURL.path
                if !r.url.standardizedFileURL.path.hasPrefix(rootPath + "/") {
                    throw ZipError.invalid("内部错误：解压路径越界")
                }
            }
            results.append(["zip": zip.lastPathComponent, "ok": true, "files": files])
        } catch {
            results.append(["zip": zip.lastPathComponent, "ok": false, "error": "\(error)"])
        }
    }
    let payload: [String: Any] = ["selftest": true, "cache": cacheBase.path, "results": results]
    if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
       let text = String(data: data, encoding: .utf8) {
        print(text)
    }
    try? fm.removeItem(at: cacheBase)
    return 0
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--selftest" {
    let path = arguments.count > 1 ? arguments[1] : FileManager.default.currentDirectoryPath + "/fixtures"
    exit(runSelfTest(fixturesPath: path))
}
if arguments.first == "--version" {
    print("DownloadFlow 0.1.0")
    exit(0)
}

// MARK: - App bootstrap

/// Command-line overrides (passed via `open -n build/DownloadFlow.app --args --log ... --watch-dir ...`).
/// Environment variables DOWNLOADFLOW_LOG / DOWNLOADFLOW_DOWNLOAD_DIR / DOWNLOADFLOW_CACHE_DIR also work.
let launchConfig = LaunchConfig.parse(arguments)

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

struct LaunchConfig {
    var logPath: String?
    var watchDir: String?
    var cacheDir: String?
    var stabilityMs: Int?
    var lang: String?

    static func parse(_ args: [String]) -> LaunchConfig {
        var c = LaunchConfig()
        var i = 0
        while i < args.count {
            let a = args[i]
            func value() -> String? {
                guard i + 1 < args.count else { return nil }
                i += 1
                return args[i]
            }
            switch a {
            case "--log": c.logPath = value()
            case "--watch-dir": c.watchDir = value()
            case "--cache-dir": c.cacheDir = value()
            case "--stability-ms": c.stabilityMs = value().flatMap { Int($0) }
            case "--lang": c.lang = value()
            default: break
            }
            i += 1
        }
        return c
    }
}

#!/usr/bin/env swift
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

struct CDPError: Error, CustomStringConvertible {
    let description: String
}

final class CDP {
    private let task: URLSessionWebSocketTask
    private let session: URLSession
    private var nextID = 1

    init(wsURL: URL) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
        task = session.webSocketTask(with: wsURL)
        task.resume()
    }

    deinit {
        task.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
    }

    func send(method: String, params: [String: Any] = [:]) -> [String: Any] {
        let id = nextID
        nextID += 1
        let payload: [String: Any] = ["id": id, "method": method, "params": params]
        let data = try! JSONSerialization.data(withJSONObject: payload)
        let text = String(data: data, encoding: .utf8)!
        let sem = DispatchSemaphore(value: 0)
        var sendError: Error?
        task.send(.string(text)) { error in
            sendError = error
            sem.signal()
        }
        sem.wait()
        if let sendError { fail("WebSocket send failed: \(sendError)") }

        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            let receiveSem = DispatchSemaphore(value: 0)
            var received: Result<URLSessionWebSocketTask.Message, Error>?
            task.receive { result in
                received = result
                receiveSem.signal()
            }
            receiveSem.wait()
            guard let received else { continue }
            switch received {
            case .failure(let error):
                fail("WebSocket receive failed: \(error)")
            case .success(let message):
                let raw: Data?
                switch message {
                case .string(let s): raw = s.data(using: .utf8)
                case .data(let d): raw = d
                @unknown default: raw = nil
                }
                guard let raw, let object = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { continue }
                if let responseID = object["id"] as? Int, responseID == id {
                    if let error = object["error"] as? [String: Any] {
                        fail("CDP error for \(method): \(error["message"] ?? "unknown")")
                    }
                    return object["result"] as? [String: Any] ?? [:]
                }
            }
        }
        fail("Timed out waiting for CDP response to \(method)")
    }

    func evaluate(expression: String) -> Any? {
        let result = send(method: "Runtime.evaluate", params: [
            "expression": expression,
            "returnByValue": true,
            "awaitPromise": true,
            "userGesture": true
        ])
        if let details = result["exceptionDetails"] as? [String: Any] {
            let text = ((details["exception"] as? [String: Any])?["description"] as? String) ?? (details["text"] as? String) ?? "evaluation error"
            fail("JavaScript error: \(text)")
        }
        guard let remote = result["result"] as? [String: Any] else { return nil }
        if let value = remote["value"] { return value }
        if let unserializable = remote["unserializableValue"] { return unserializable }
        if let description = remote["description"] { return description }
        return nil
    }
}

func fetchTargets(port: Int) -> [[String: Any]] {
    let url = URL(string: "http://127.0.0.1:\(port)/json/list")!
    let sem = DispatchSemaphore(value: 0)
    var output: [[String: Any]] = []
    var failure: Error?
    URLSession.shared.dataTask(with: url) { data, _, error in
        if let error { failure = error }
        else if let data, let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            output = list
        }
        sem.signal()
    }.resume()
    sem.wait()
    if let failure { fail("Cannot reach Chrome DevTools on port \(port): \(failure.localizedDescription)") }
    return output
}

func printJSON(_ value: Any?) {
    if let value, JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), let text = String(data: data, encoding: .utf8) {
        print(text)
    } else if let value {
        print(value)
    } else {
        print("null")
    }
}

var args = Array(CommandLine.arguments.dropFirst())
var port = 9222
var match: String?
var filtered: [String] = []
var i = 0
while i < args.count {
    switch args[i] {
    case "--port":
        guard i + 1 < args.count, let p = Int(args[i + 1]) else { fail("--port needs a number") }
        port = p
        i += 2
    case "--match":
        guard i + 1 < args.count else { fail("--match needs a substring") }
        match = args[i + 1]
        i += 2
    default:
        filtered.append(args[i])
        i += 1
    }
}
args = filtered

guard let command = args.first else {
    fail("usage: cdp <tabs|eval|navigate|set-fullscreen> [args] [--port 9222] [--match substring]")
}

let pages = fetchTargets(port: port).filter { ($0["type"] as? String) == "page" }
if command == "tabs" {
    for page in pages {
        print("\(page["id"] ?? "?")\t\(page["url"] ?? "")\t\(page["title"] ?? "")")
    }
    exit(0)
}

let selected = pages.first { page in
    guard let match else { return true }
    return ((page["url"] as? String) ?? "").contains(match) || ((page["title"] as? String) ?? "").contains(match)
} ?? pages.first
guard let page = selected, let wsString = page["webSocketDebuggerUrl"] as? String, let wsURL = URL(string: wsString) else {
    fail("No matching page target found")
}
let cdp = CDP(wsURL: wsURL)

switch command {
case "eval":
    guard args.count >= 2 else { fail("usage: cdp eval '<javascript>'") }
    let expression = args.dropFirst().joined(separator: " ")
    printJSON(cdp.evaluate(expression: expression))

case "navigate":
    guard args.count >= 2, let url = URL(string: args[1]) else { fail("usage: cdp navigate <url>") }
    _ = cdp.send(method: "Page.navigate", params: ["url": url.absoluteString])
    for _ in 0..<80 {
        Thread.sleep(forTimeInterval: 0.15)
        if let state = cdp.evaluate(expression: "document.readyState") as? String, state == "complete" {
            print("loaded \(url.absoluteString)")
            exit(0)
        }
    }
    fail("Timed out waiting for page load")

case "set-fullscreen":
    guard args.count >= 2 else { fail("usage: cdp set-fullscreen <true|false>") }
    let value = args[1] == "true"
    // Fullscreen via Browser.setWindowBounds requires the browser target, but on macOS
    // Chrome exposes windowState through Browser.getWindowForTarget.
    let window = cdp.send(method: "Browser.getWindowForTarget")
    guard let windowID = window["windowId"] as? Int else { fail("No windowId") }
    _ = cdp.send(method: "Browser.setWindowBounds", params: ["windowId": windowID, "bounds": ["windowState": value ? "fullscreen" : "normal"]])
    print("window \(windowID) fullscreen=\(value)")

case "newtab":
    let url = args.count >= 2 ? args[1] : "about:blank"
    let r = cdp.send(method: "Target.createTarget", params: ["url": url])
    print("created target \(r["targetId"] ?? "")")

case "activate":
    guard args.count >= 2 else { fail("usage: cdp activate <targetId>") }
    _ = cdp.send(method: "Target.activateTarget", params: ["targetId": args[1]])
    print("activated \(args[1])")

case "window-state":
    let w = cdp.send(method: "Browser.getWindowForTarget")
    guard let wid = w["windowId"] as? Int else { fail("no windowId") }
    let b = cdp.send(method: "Browser.getWindowBounds", params: ["windowId": wid])
    let bounds = (b["bounds"] as? [String: Any]) ?? [:]
    var flat: [String: Any] = ["windowId": wid]
    for (k, v) in bounds { flat[k] = v }
    printJSON(flat)

case "drag":
    guard args.count >= 5, let x = Double(args[1]), let y = Double(args[2]) else {
        fail("usage: cdp drag <x> <y> <file> [more files...]")
    }
    let files = Array(args.dropFirst(3))
    let data: [String: Any] = ["items": [], "files": files, "dragOperationsMask": 1]
    _ = cdp.send(method: "Input.dispatchDragEvent", params: ["type": "dragEnter", "x": x, "y": y, "data": data])
    _ = cdp.send(method: "Input.dispatchDragEvent", params: ["type": "dragOver", "x": x, "y": y, "data": data])
    _ = cdp.send(method: "Input.dispatchDragEvent", params: ["type": "drop", "x": x, "y": y, "data": data])
    print("dispatched drop of \(files.count) file(s) at \(x),\(y)")

default:
    fail("unknown command: \(command)")
}

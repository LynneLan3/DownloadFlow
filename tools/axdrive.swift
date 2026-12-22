#!/usr/bin/env swift
import Foundation
import AppKit
import ApplicationServices

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func sleepMs(_ ms: Int) {
    Thread.sleep(forTimeInterval: Double(ms) / 1000.0)
}

func mouse(_ type: CGEventType, at point: CGPoint, button: CGMouseButton = .left, clickState: Int64 = 1) {
    guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button) else {
        fail("could not create mouse event")
    }
    event.setIntegerValueField(.mouseEventClickState, value: clickState)
    event.post(tap: .cghidEventTap)
}

func flags(_ names: [String]) -> CGEventFlags {
    var result: CGEventFlags = []
    for name in names {
        switch name.lowercased() {
        case "cmd", "command": result.insert(.maskCommand)
        case "ctrl", "control": result.insert(.maskControl)
        case "alt", "option": result.insert(.maskAlternate)
        case "shift": result.insert(.maskShift)
        case "fn": result.insert(.maskSecondaryFn)
        default: fail("unknown modifier: \(name)")
        }
    }
    return result
}

func key(_ code: CGKeyCode, down: Bool, eventFlags: CGEventFlags) {
    guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else {
        fail("could not create key event")
    }
    event.flags = eventFlags
    event.post(tap: .cghidEventTap)
}

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else {
    fail("usage: axdrive <trusted|frontmost|pos|windows|move|glide|click|drag|key|type> ...")
}

switch command {
case "trusted":
    print(AXIsProcessTrusted() ? "true" : "false")

case "frontmost":
    if let app = NSWorkspace.shared.frontmostApplication {
        print("\(app.localizedName ?? "unknown") pid=\(app.processIdentifier)")
    } else {
        print("unknown")
    }

case "activate":
    guard args.count >= 2, let pid = Int32(args[1]), let app = NSRunningApplication(processIdentifier: pid) else {
        fail("usage: axdrive activate <pid>; process not found")
    }
    print(app.activate(options: [.activateAllWindows]) ? "activated" : "activation-requested")

case "hide":
    guard args.count >= 2, let pid = Int32(args[1]), let app = NSRunningApplication(processIdentifier: pid) else {
        fail("usage: axdrive hide <pid>; process not found")
    }
    print(app.hide() ? "hidden" : "hide-failed")

case "unhide":
    guard args.count >= 2, let pid = Int32(args[1]), let app = NSRunningApplication(processIdentifier: pid) else {
        fail("usage: axdrive unhide <pid>; process not found")
    }
    print(app.unhide() ? "unhidden" : "unhide-failed")

case "pos":
    let p = CGEvent(source: nil)?.location ?? .zero
    print("\(Int(p.x)) \(Int(p.y))")

case "windows", "allwindows":
    let options: CGWindowListOption = command == "allwindows" ? [.optionAll, .excludeDesktopElements] : [.optionOnScreenOnly, .excludeDesktopElements]
    let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
    for window in list {
        let owner = window[kCGWindowOwnerName as String] as? String ?? "?"
        let name = window[kCGWindowName as String] as? String ?? ""
        let layer = window[kCGWindowLayer as String] as? Int ?? 0
        let number = window[kCGWindowNumber as String] as? Int ?? 0
        let alpha = window[kCGWindowAlpha as String] as? Double ?? 0
        let bounds = window[kCGWindowBounds as String] as? [String: Any] ?? [:]
        let x = bounds["X"] as? Double ?? 0
        let y = bounds["Y"] as? Double ?? 0
        let w = bounds["Width"] as? Double ?? 0
        let h = bounds["Height"] as? Double ?? 0
        print("\(owner)\t\(number)\tlayer=\(layer)\talpha=\(alpha)\t\(Int(x)),\(Int(y)),\(Int(w)),\(Int(h))\t\(name)")
    }

case "move":
    guard args.count >= 3, let x = Double(args[1]), let y = Double(args[2]) else { fail("usage: axdrive move x y") }
    mouse(.mouseMoved, at: CGPoint(x: x, y: y))
    sleepMs(80)

case "glide":
    // Smooth single-process cursor glide: glide x y durationMs [hz]
    guard args.count >= 4, let x = Double(args[1]), let y = Double(args[2]), let ms = Int(args[3]) else {
        fail("usage: axdrive glide x y durationMs [hz]")
    }
    let hz = args.count >= 5 ? (Int(args[4]) ?? 60) : 60
    let start = CGEvent(source: nil)?.location ?? .zero
    let steps = max(2, ms * hz / 1000)
    let stepMs = Double(ms) / Double(steps)
    for i in 1...steps {
        let t = Double(i) / Double(steps)
        let e = t * t * (3 - 2 * t)
        let p = CGPoint(x: start.x + (x - start.x) * e, y: start.y + (y - start.y) * e)
        mouse(.mouseMoved, at: p)
        Thread.sleep(forTimeInterval: stepMs / 1000.0)
    }
    mouse(.mouseMoved, at: CGPoint(x: x, y: y))

case "click":
    guard args.count >= 3, let x = Double(args[1]), let y = Double(args[2]) else { fail("usage: axdrive click x y [count] [right]") }
    let count = args.count >= 4 ? Int(args[3]) ?? 1 : 1
    let isRight = args.contains("right")
    let p = CGPoint(x: x, y: y)
    mouse(.mouseMoved, at: p)
    sleepMs(100)
    let down: CGEventType = isRight ? .rightMouseDown : .leftMouseDown
    let up: CGEventType = isRight ? .rightMouseUp : .leftMouseUp
    let button: CGMouseButton = isRight ? .right : .left
    for i in 1...max(1, count) {
        mouse(down, at: p, button: button, clickState: Int64(i))
        sleepMs(45)
        mouse(up, at: p, button: button, clickState: Int64(i))
        sleepMs(80)
    }

case "drag":
    guard args.count >= 5, let x1 = Double(args[1]), let y1 = Double(args[2]), let x2 = Double(args[3]), let y2 = Double(args[4]) else {
        fail("usage: axdrive drag x1 y1 x2 y2 [durationMs] [holdMs]")
    }
    let duration = args.count >= 6 ? Int(args[5]) ?? 900 : 900
    let hold = args.count >= 7 ? Int(args[6]) ?? 200 : 200
    let start = CGPoint(x: x1, y: y1)
    let end = CGPoint(x: x2, y: y2)
    mouse(.mouseMoved, at: start)
    sleepMs(120)
    mouse(.leftMouseDown, at: start)
    sleepMs(hold)
    let steps = max(12, duration / 18)
    for i in 1...steps {
        let t = Double(i) / Double(steps)
        // Smoothstep easing: slow start, fast middle, slow end.
        let e = t * t * (3 - 2 * t)
        let p = CGPoint(x: start.x + (end.x - start.x) * e, y: start.y + (end.y - start.y) * e)
        mouse(.leftMouseDragged, at: p)
        sleepMs(max(8, duration / steps))
    }
    // A couple of final stationary drag events help web drop targets register.
    for _ in 0..<3 {
        mouse(.leftMouseDragged, at: end)
        sleepMs(90)
    }
    sleepMs(hold)
    mouse(.leftMouseUp, at: end)
    sleepMs(150)

case "key":
    guard args.count >= 2, let code = UInt16(args[1]) else { fail("usage: axdrive key keycode [mods...]") }
    let mods = flags(Array(args.dropFirst(2)))
    key(code, down: true, eventFlags: mods)
    sleepMs(60)
    key(code, down: false, eventFlags: mods)
    sleepMs(80)

case "type":
    guard args.count >= 2 else { fail("usage: axdrive type text") }
    let text = args.dropFirst().joined(separator: " ")
    let units = Array(text.utf16)
    guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
          let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else {
        fail("could not create typing events")
    }
    units.withUnsafeBufferPointer { buffer in
        down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress!)
        up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress!)
    }
    down.post(tap: .cghidEventTap)
    sleepMs(40)
    up.post(tap: .cghidEventTap)
    sleepMs(80)

default:
    fail("unknown command: \(command)")
}

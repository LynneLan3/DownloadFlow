import AppKit
import CoreGraphics
import CoreText

let S = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!

func hex(_ v: UInt32, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255.0, green: CGFloat((v >> 8) & 0xff) / 255.0, blue: CGFloat(v & 0xff) / 255.0, alpha: a)
}

func linGrad(_ ctx: CGContext, _ colors: [CGColor], _ locs: [CGFloat], _ p0: CGPoint, _ p1: CGPoint) {
    let g = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locs)!
    ctx.drawLinearGradient(g, start: p0, end: p1, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
func radGrad(_ ctx: CGContext, _ colors: [CGColor], _ locs: [CGFloat], _ c: CGPoint, _ r0: CGFloat, _ r1: CGFloat) {
    let g = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locs)!
    ctx.drawRadialGradient(g, startCenter: c, startRadius: r0, endCenter: c, endRadius: r1, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).cgPath
}

// draw a bezier arrow: shaft + solid rounded head, gradient filled.
func drawArrow(_ ctx: CGContext, p0: CGPoint, c1: CGPoint, c2: CGPoint, p1: CGPoint, shaft: CGFloat, headW: CGFloat, headL: CGFloat,
               colors: [CGColor], locs: [CGFloat], gradStart: CGPoint, gradEnd: CGPoint, base: CGColor) {
    var tx = p1.x - c2.x, ty = p1.y - c2.y
    let tl = sqrt(tx * tx + ty * ty); tx /= tl; ty /= tl
    // stop the shaft inside the head so its round cap never pokes past the tip
    let d = headL * 0.86
    let endS = CGPoint(x: p1.x - tx * d, y: p1.y - ty * d)
    let c2s = CGPoint(x: c2.x - tx * d, y: c2.y - ty * d)
    let curve = CGMutablePath()
    curve.move(to: p0)
    curve.addCurve(to: endS, control1: c1, control2: c2s)
    let shaftPath = curve.copy(strokingWithWidth: shaft, lineCap: .round, lineJoin: .round, miterLimit: 10, transform: .identity)
    let nx = -ty, ny = tx
    let baseP = CGPoint(x: p1.x - tx * (headL * 0.76), y: p1.y - ty * (headL * 0.76))
    let tip = CGPoint(x: p1.x + tx * (headL * 0.24), y: p1.y + ty * (headL * 0.24))
    let left = CGPoint(x: baseP.x + nx * headW / 2, y: baseP.y + ny * headW / 2)
    let right = CGPoint(x: baseP.x - nx * headW / 2, y: baseP.y - ny * headW / 2)
    let tri = CGMutablePath()
    tri.move(to: tip); tri.addLine(to: left); tri.addLine(to: right); tri.closeSubpath()

    // solid pass with shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 20), blur: 30, color: hex(0x001140, 0.5))
    ctx.addPath(shaftPath); ctx.setFillColor(base); ctx.fillPath()
    ctx.addPath(tri); ctx.setFillColor(base); ctx.fillPath()
    ctx.restoreGState()

    // gradient pass (draw each shape separately so opposite winding never cancels)
    ctx.saveGState()
    ctx.addPath(shaftPath); ctx.clip()
    linGrad(ctx, colors, locs, gradStart, gradEnd)
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(tri); ctx.clip()
    linGrad(ctx, colors, locs, gradStart, gradEnd)
    ctx.restoreGState()
}

func text(_ ctx: CGContext, _ str: String, at p: CGPoint, size: CGFloat, weight: NSFont.Weight, color: NSColor, tracking: CGFloat = 0, centeredIn w: CGFloat? = nil) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .kern: tracking]
    let s = NSAttributedString(string: str, attributes: attrs)
    let line = CTLineCreateWithAttributedString(s)
    let bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
    var x = p.x
    if let w = w { x = p.x + (w - bounds.width) / 2 - bounds.origin.x }
    ctx.saveGState()
    ctx.textMatrix = .identity
    // context is flipped (top-left origin); flip text back locally
    ctx.translateBy(x: x, y: p.y)
    ctx.scaleBy(x: 1, y: -1)
    ctx.textPosition = CGPoint(x: 0, y: 0)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

func render() -> CGImage {
    let ctx = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // flipped: top-left origin, y down
    ctx.translateBy(x: 0, y: CGFloat(S))
    ctx.scaleBy(x: CGFloat(S) / 1024.0, y: -CGFloat(S) / 1024.0)
    ctx.scaleBy(x: 1.0 / (CGFloat(S) / 1024.0), y: 1.0 / (CGFloat(S) / 1024.0))
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // ---------------- background squircle ----------------
    let body = rr(100, 100, 824, 824, 186)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 26), blur: 44, color: hex(0x00123A, 0.42))
    ctx.addPath(body); ctx.setFillColor(hex(0x0E5BFF)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(body); ctx.clip()
    linGrad(ctx, [hex(0x4DA6FF), hex(0x1470FF), hex(0x0B44E0)], [0, 0.52, 1], CGPoint(x: 512, y: 96), CGPoint(x: 512, y: 928))
    radGrad(ctx, [hex(0xFFFFFF, 0.38), hex(0xFFFFFF, 0.0)], [0, 1], CGPoint(x: 330, y: 190), 0, 520)
    radGrad(ctx, [hex(0x041B8A, 0.0), hex(0x03127A, 0.40)], [0, 1], CGPoint(x: 720, y: 900), 120, 620)
    ctx.restoreGState()

    // rim light
    ctx.saveGState()
    ctx.addPath(rr(104, 104, 816, 816, 182)); ctx.setStrokeColor(hex(0xFFFFFF, 0.26)); ctx.setLineWidth(5); ctx.strokePath()
    ctx.restoreGState()

    // ---------------- floating panel ----------------
    let pw: CGFloat = 584, ph: CGFloat = 480
    let px: CGFloat = 206, py: CGFloat = 286
    let panel = rr(px, py, pw, ph, 88)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 30), blur: 48, color: hex(0x000B2E, 0.5))
    ctx.addPath(panel); ctx.setFillColor(hex(0x1B1F29)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(panel); ctx.clip()
    linGrad(ctx, [hex(0x313848), hex(0x1D212C), hex(0x13161E)], [0, 0.45, 1], CGPoint(x: 480, y: py), CGPoint(x: 520, y: py + ph))
    // top sheen
    linGrad(ctx, [hex(0xFFFFFF, 0.12), hex(0xFFFFFF, 0.0)], [0, 1], CGPoint(x: 0, y: py), CGPoint(x: 0, y: py + 150))
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(rr(px + 2.5, py + 2.5, pw - 5, ph - 5, 86)); ctx.setStrokeColor(hex(0xFFFFFF, 0.17)); ctx.setLineWidth(5); ctx.strokePath()
    ctx.restoreGState()

    // header: ZIP chip + title bars
    let chipX = px + 44, chipY = py + 42
    ctx.saveGState()
    ctx.addPath(rr(chipX, chipY, 108, 50, 15))
    ctx.setFillColor(hex(0xF5A524)); ctx.fillPath()
    ctx.restoreGState()
    let nsBg = NSGraphicsContext(cgContext: ctx, flipped: true)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsBg
    text(ctx, "ZIP", at: CGPoint(x: chipX + 16, y: chipY + 36), size: 31, weight: .heavy, color: NSColor(srgbRed: 0.24, green: 0.15, blue: 0.0, alpha: 0.92), tracking: 2)
    NSGraphicsContext.restoreGraphicsState()

    // title bars
    ctx.saveGState()
    ctx.addPath(rr(px + 176, py + 47, 236, 21, 10.5)); ctx.setFillColor(hex(0xE8ECF5, 0.92)); ctx.fillPath()
    ctx.addPath(rr(px + 176, py + 78, 142, 13, 6.5)); ctx.setFillColor(hex(0x9AA6BD, 0.55)); ctx.fillPath()
    ctx.restoreGState()

    // rows
    let rx = px + 34
    let rw = pw - 68
    let rh: CGFloat = 84
    let gap: CGFloat = 18
    let rowY: [CGFloat] = [py + 128, py + 128 + rh + gap, py + 128 + (rh + gap) * 2]

    // row 1 (selected, blue)
    ctx.saveGState()
    let r0 = rr(rx, rowY[0], rw, rh, 24)
    ctx.setShadow(offset: CGSize(width: 0, height: 12), blur: 22, color: hex(0x0A66FF, 0.45))
    ctx.addPath(r0); ctx.setFillColor(hex(0x0E7BFF)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(r0); ctx.clip()
    linGrad(ctx, [hex(0x4AA8FF), hex(0x0C6DFF), hex(0x0A5BF0)], [0, 0.5, 1], CGPoint(x: rx, y: rowY[0]), CGPoint(x: rx + rw, y: rowY[0] + rh))
    ctx.restoreGState()

    // check circle in row1
    let cc = CGPoint(x: rx + 44, y: rowY[0] + rh / 2)
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: cc.x - 22, y: cc.y - 22, width: 44, height: 44)); ctx.setFillColor(hex(0xFFFFFF)); ctx.fillPath()
    // check mark
    let ck = CGMutablePath(); ck.move(to: CGPoint(x: cc.x - 10, y: cc.y + 1)); ck.addLine(to: CGPoint(x: cc.x - 3, y: cc.y + 8)); ck.addLine(to: CGPoint(x: cc.x + 11, y: cc.y - 8))
    ctx.addPath(ck); ctx.setStrokeColor(hex(0x0B63FF)); ctx.setLineWidth(6.5); ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.strokePath()
    ctx.restoreGState()

    // row1 chip + bar
    ctx.saveGState()
    ctx.addPath(rr(rx + 84, rowY[0] + 23, 64, 38, 11)); ctx.setFillColor(hex(0xFFFFFF, 0.26)); ctx.fillPath()
    ctx.addPath(rr(rx + 166, rowY[0] + 27, 222, 30, 15)); ctx.setFillColor(hex(0xFFFFFF, 0.96)); ctx.fillPath()
    ctx.restoreGState()

    // row 2
    ctx.saveGState()
    ctx.addPath(rr(rx, rowY[1], rw, rh, 24)); ctx.setFillColor(hex(0x2A303D)); ctx.fillPath()
    ctx.addPath(rr(rx, rowY[1], rw, rh, 24)); ctx.setStrokeColor(hex(0xFFFFFF, 0.07)); ctx.setLineWidth(2); ctx.strokePath()
    ctx.addPath(rr(rx + 22, rowY[1] + 23, 64, 38, 11)); ctx.setFillColor(hex(0x37D9A0)); ctx.fillPath()
    ctx.addPath(rr(rx + 104, rowY[1] + 27, 192, 30, 15)); ctx.setFillColor(hex(0xDDE4F0, 0.80)); ctx.fillPath()
    ctx.restoreGState()

    // row 3
    ctx.saveGState()
    ctx.addPath(rr(rx, rowY[2], rw, rh, 24)); ctx.setFillColor(hex(0x262C38)); ctx.fillPath()
    ctx.addPath(rr(rx, rowY[2], rw, rh, 24)); ctx.setStrokeColor(hex(0xFFFFFF, 0.07)); ctx.setLineWidth(2); ctx.strokePath()
    ctx.addPath(rr(rx + 22, rowY[2] + 23, 64, 38, 11)); ctx.setFillColor(hex(0xA78BFA)); ctx.fillPath()
    ctx.addPath(rr(rx + 104, rowY[2] + 27, 150, 30, 15)); ctx.setFillColor(hex(0xC9D2E3, 0.58)); ctx.fillPath()
    ctx.restoreGState()

    // ---------------- flying arrow ----------------
    drawArrow(ctx, p0: CGPoint(x: 664, y: 456), c1: CGPoint(x: 800, y: 456), c2: CGPoint(x: 800, y: 356), p1: CGPoint(x: 836, y: 234),
              shaft: 56, headW: 146, headL: 138,
              colors: [hex(0xFFE690), hex(0xFFB62E), hex(0xFF9306)], locs: [0, 0.5, 1],
              gradStart: CGPoint(x: 690, y: 500), gradEnd: CGPoint(x: 870, y: 210), base: hex(0xFFAE22))

    return ctx.makeImage()!
}

let args = CommandLine.arguments
let out = args.count > 1 ? args[1] : "icon-1024.png"
let img = render()
let rep = NSBitmapImageRep(cgImage: img)
let data = rep.representation(using: .png, properties: [:])!
try! data.write(to: URL(fileURLWithPath: out))
print("wrote \(out) \(img.width)x\(img.height)")

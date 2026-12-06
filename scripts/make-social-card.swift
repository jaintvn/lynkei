#!/usr/bin/env swift
// Draws the GitHub social preview card (1280×640, content kept inside GitHub's 40 pt safe border).
//   swift scripts/make-social-card.swift   → apple/Lynkei/Resources/SocialCard-1280x640.png
import AppKit

let W = 1280, H = 640
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                           isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
let g = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = g
let ctx = g.cgContext
let cs = CGColorSpaceCreateDeviceRGB()

// background
let bg = CGGradient(colorsSpace: cs, colors: [CGColor(red: 0.13, green: 0.15, blue: 0.27, alpha: 1), CGColor(red: 0.05, green: 0.055, blue: 0.09, alpha: 1)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: CGFloat(H)), end: CGPoint(x: CGFloat(W), y: 0), options: [])

let indigo = CGColor(red: 0.62, green: 0.67, blue: 1, alpha: 1)
let green = CGColor(red: 0.35, green: 0.93, blue: 0.7, alpha: 1)

func mark(in r: CGRect) {
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + (1 - y) * r.height) }
    let w = 0.085 * r.width, ring = 0.095 * r.width
    let a = (x: 0.26, y: 0.24), b = (x: 0.26, y: 0.76), c = (x: 0.74, y: 0.76)
    ctx.setStrokeColor(indigo); ctx.setLineWidth(w); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    let path = CGMutablePath()
    path.move(to: p(a.x, a.y + 0.12))
    path.addArc(tangent1End: p(b.x, b.y), tangent2End: p(c.x - 0.12, c.y), radius: 0.13 * r.width)
    path.addLine(to: p(c.x - 0.12, c.y))
    ctx.addPath(path); ctx.strokePath()
    for n in [a, c] {
        let q = p(n.x, n.y)
        ctx.setLineWidth(w * 0.9)
        ctx.strokeEllipse(in: CGRect(x: q.x - ring, y: q.y - ring, width: ring * 2, height: ring * 2))
    }
    let d = 0.055 * r.width, q = p(0.50, b.y)
    ctx.setFillColor(green); ctx.fillEllipse(in: CGRect(x: q.x - d, y: q.y - d, width: d * 2, height: d * 2))
}

func text(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, centerX: CGFloat, baselineY: CGFloat, tracking: CGFloat = 0) {
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .kern: tracking]
    let str = NSAttributedString(string: s, attributes: attrs)
    let sz = str.size()
    str.draw(at: NSPoint(x: centerX - sz.width / 2, y: baselineY))
}

// Row: mark + wordmark, centred. Canvas y is from the bottom.
let markSize: CGFloat = 190
let word = NSAttributedString(string: "Lynkei", attributes: [.font: NSFont.systemFont(ofSize: 150, weight: .bold), .kern: -3])
let gap: CGFloat = 20
let rowW = markSize + gap + word.size().width
let x0 = (CGFloat(W) - rowW) / 2
let rowMid: CGFloat = 430
mark(in: CGRect(x: x0, y: rowMid - markSize / 2, width: markSize, height: markSize))
NSAttributedString(string: "Lynkei", attributes: [.font: NSFont.systemFont(ofSize: 150, weight: .bold), .foregroundColor: NSColor.white, .kern: -3])
    .draw(at: NSPoint(x: x0 + markSize + gap, y: rowMid - word.size().height / 2 - 6))

let cx = CGFloat(W) / 2
text("Open-source network inspector for Mac", size: 46, weight: .semibold, color: .white, centerX: cx, baselineY: 250)
text("Inspect, edit and replay HTTPS traffic from iOS, Android and the web", size: 34, weight: .regular, color: NSColor(white: 1, alpha: 0.68), centerX: cx, baselineY: 190)

// feature line
text("Rules  ·  Breakpoints  ·  Mocks  ·  GraphQL & gRPC  ·  MCP for AI agents", size: 26, weight: .medium,
     color: NSColor(red: 0.62, green: 0.67, blue: 1, alpha: 1), centerX: cx, baselineY: 110)
NSGraphicsContext.restoreGraphicsState()

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let out = root.appendingPathComponent("apple/Lynkei/Resources/SocialCard-1280x640.png")
try rep.representation(using: .png, properties: [:])!.write(to: out)
print("wrote", out.path)

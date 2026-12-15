// Renders the Reflex app icon (1024 px). Regenerate the asset catalog with:
//   swift scripts/render-app-icon.swift icon-1024.png
//   for s in 16 32 64 128 256 512 1024; do sips -z $s $s icon-1024.png --out App/Assets.xcassets/AppIcon.appiconset/icon_$s.png; done
import AppKit
import CoreGraphics

let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func c(_ h: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat((h>>16)&255)/255, green: CGFloat((h>>8)&255)/255, blue: CGFloat(h&255)/255, alpha: a) }

// macOS icon grid: 824 body, 100 margin, radius ~185
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let squircle = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
// drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: c(0x000000, 0.35))
ctx.addPath(squircle); ctx.setFillColor(c(0x1B1A3A)); ctx.fillPath()
ctx.restoreGState()
// background gradient
ctx.saveGState(); ctx.addPath(squircle); ctx.clip()
let bg = CGGradient(colorsSpace: cs, colors: [c(0x5B3FD9), c(0x231C5C), c(0x0F0D24)] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 260, y: 924), end: CGPoint(x: 760, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
// soft glow behind tip
let tip = CGPoint(x: 482, y: 613)
let glow = CGGradient(colorsSpace: cs, colors: [c(0xFF9A3C, 0.55), c(0xFF9A3C, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: tip, startRadius: 0, endCenter: tip, endRadius: 300, options: [])
ctx.restoreGState()

// rays (orange) around tip, upper-left quadrant
ctx.setLineCap(.round); ctx.setLineWidth(34); ctx.setStrokeColor(c(0xFFA24A))
for deg in [100.0, 145.0, 190.0] {
  let a = deg * .pi / 180
  let r0: CGFloat = 70, r1: CGFloat = 150
  ctx.move(to: CGPoint(x: tip.x + r0*cos(a), y: tip.y + r0*sin(a)))
  ctx.addLine(to: CGPoint(x: tip.x + r1*cos(a), y: tip.y + r1*sin(a)))
}
ctx.strokePath()

// cursor arrow (tip at `tip`, pointing up-left)
let arrow = CGMutablePath()
let pts: [CGPoint] = [
  CGPoint(x: 0, y: 0), CGPoint(x: 0, y: -330), CGPoint(x: 82, y: -252),
  CGPoint(x: 142, y: -380), CGPoint(x: 204, y: -352), CGPoint(x: 146, y: -226),
  CGPoint(x: 252, y: -226)
].map { CGPoint(x: tip.x + $0.x, y: tip.y + $0.y) }
// rounded polygon
let rad: CGFloat = 22
let n = pts.count
for i in 0..<n {
  let p0 = pts[(i+n-1)%n], p1 = pts[i], p2 = pts[(i+1)%n]
  let m0 = CGPoint(x: (p0.x+p1.x)/2, y: (p0.y+p1.y)/2)
  if i == 0 { arrow.move(to: m0) }
  arrow.addArc(tangent1End: p1, tangent2End: p2, radius: rad)
}
arrow.closeSubpath()
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 10, height: -18), blur: 30, color: c(0x000000, 0.5))
ctx.addPath(arrow); ctx.setFillColor(c(0xFFFFFF)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState(); ctx.addPath(arrow); ctx.clip()
let fg = CGGradient(colorsSpace: cs, colors: [c(0xFFFFFF), c(0xE4E1F5)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(fg, start: tip, end: CGPoint(x: tip.x + 200, y: tip.y - 380), options: [])
ctx.restoreGState()
ctx.addPath(arrow); ctx.setLineWidth(18); ctx.setLineJoin(.round); ctx.setStrokeColor(c(0x15122E)); ctx.strokePath()

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

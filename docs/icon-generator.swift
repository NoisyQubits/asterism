import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
func grad(_ a: UInt32, _ b: UInt32) -> CGGradient { CGGradient(colorsSpace: cs, colors: [c(a), c(b)] as CFArray, locations: [0, 1])! }
func circle(_ r: CGFloat, _ cx: CGFloat = 512, _ cy: CGFloat = 512) -> CGPath { CGPath(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r), transform: nil) }
func fillGrad(_ path: CGPath, _ g: CGGradient, top: CGFloat, bottom: CGFloat) {
    ctx.saveGState(); ctx.addPath(path); ctx.clip()
    ctx.drawLinearGradient(g, start: CGPoint(x: 512, y: top), end: CGPoint(x: 512, y: bottom), options: [])
    ctx.restoreGState()
}

// Background squircle with shadow (macOS icon grid: 824pt body)
let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: c(0x000000, 0.35))
ctx.addPath(body); ctx.setFillColor(c(0x101B3D)); ctx.fillPath()
ctx.restoreGState()
fillGrad(body, grad(0x2D4BA0, 0x0C1533), top: 924, bottom: 100)
// subtle top sheen
fillGrad(body, CGGradient(colorsSpace: cs, colors: [c(0xFFFFFF, 0.10), c(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!, top: 924, bottom: 560)

// Vault door
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: c(0x000000, 0.45))
ctx.addPath(circle(300)); ctx.setFillColor(c(0x9AA4B2)); ctx.fillPath()
ctx.restoreGState()
fillGrad(circle(300), grad(0xF2F5F9, 0x8E99A9), top: 812, bottom: 212)
ctx.addPath(circle(291)); ctx.setStrokeColor(c(0x5B6576, 0.55)); ctx.setLineWidth(10); ctx.strokePath()

// Inner plate
fillGrad(circle(222), grad(0xA9B3C1, 0xDCE2EA), top: 734, bottom: 290)
ctx.addPath(circle(222)); ctx.setStrokeColor(c(0x5B6576, 0.6)); ctx.setLineWidth(8); ctx.strokePath()

// Bolts
for i in 0..<8 {
    let a = CGFloat(i) * .pi / 4 + .pi / 8
    let p = CGPoint(x: 512 + cos(a) * 258, y: 512 + sin(a) * 258)
    fillGrad(circle(17, p.x, p.y), grad(0xC4CCD7, 0x5F6A7B), top: p.y + 17, bottom: p.y - 17)
}

// Handle: three spokes with gold knobs
let gold = grad(0xF7D774, 0xC08A1E)
ctx.setLineCap(.round)
for i in 0..<3 {
    let a = CGFloat(i) * 2 * .pi / 3 + .pi / 2
    let end = CGPoint(x: 512 + cos(a) * 165, y: 512 + sin(a) * 165)
    ctx.setStrokeColor(c(0x2F3746)); ctx.setLineWidth(30)
    ctx.move(to: CGPoint(x: 512, y: 512)); ctx.addLine(to: end); ctx.strokePath()
    fillGrad(circle(30, end.x, end.y), gold, top: end.y + 30, bottom: end.y - 30)
}
// Hub with keyhole
fillGrad(circle(68), gold, top: 580, bottom: 444)
ctx.addPath(circle(68)); ctx.setStrokeColor(c(0x8A5F10, 0.7)); ctx.setLineWidth(5); ctx.strokePath()
ctx.setFillColor(c(0x2F2410))
ctx.addPath(circle(17, 512, 527)); ctx.fillPath()
ctx.move(to: CGPoint(x: 501, y: 527)); ctx.addLine(to: CGPoint(x: 523, y: 527))
ctx.addLine(to: CGPoint(x: 530, y: 478)); ctx.addLine(to: CGPoint(x: 494, y: 478)); ctx.closePath(); ctx.fillPath()

let img = ctx.makeImage()!
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)

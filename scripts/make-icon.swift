// Renders the app icon (1024x1024 PNG): four fader slots with lit caps on near-black.
// Usage: swift scripts/make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// Squircle body (macOS icon grid: 824 px body centered in 1024)
let inset: CGFloat = 100
let body = CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: NSColor.black.withAlphaComponent(0.5).cgColor)
ctx.addPath(bodyPath); ctx.setFillColor(color(0x0A0B10).cgColor); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                      colors: [color(0x1C2030).cgColor, color(0x0A0B10).cgColor] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])

let caps: [CGFloat] = [0.42, 0.70, 0.55, 0.82]
let accents: [UInt32] = [0x7AA2F7, 0x7AA2F7, 0xBB9AF7, 0xBB9AF7]
let top = body.maxY - 150, bottom = body.minY + 130
for i in 0..<4 {
    let x = body.minX + 165 + CGFloat(i) * 165
    // slot
    let slot = CGRect(x: x - 11, y: bottom, width: 22, height: top - bottom)
    ctx.addPath(CGPath(roundedRect: slot, cornerWidth: 11, cornerHeight: 11, transform: nil))
    ctx.setFillColor(color(0x05060A).cgColor); ctx.fillPath()
    let capY = bottom + (top - bottom) * caps[i]
    // lit part
    let lit = CGRect(x: x - 5, y: bottom + 6, width: 10, height: capY - bottom - 6)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 26, color: color(accents[i], 0.9).cgColor)
    ctx.addPath(CGPath(roundedRect: lit, cornerWidth: 5, cornerHeight: 5, transform: nil))
    ctx.setFillColor(color(accents[i]).cgColor); ctx.fillPath()
    ctx.restoreGState()
    // cap
    let cap = CGRect(x: x - 56, y: capY - 38, width: 112, height: 76)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 18, color: NSColor.black.withAlphaComponent(0.8).cgColor)
    ctx.addPath(CGPath(roundedRect: cap, cornerWidth: 16, cornerHeight: 16, transform: nil))
    ctx.setFillColor(color(0x2A2E3D).cgColor); ctx.fillPath()
    ctx.restoreGState()
    let capGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                             colors: [color(0x464C63).cgColor, color(0x1D202B).cgColor] as CFArray, locations: [0, 1])!
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: cap, cornerWidth: 16, cornerHeight: 16, transform: nil)); ctx.clip()
    ctx.drawLinearGradient(capGrad, start: CGPoint(x: 0, y: cap.maxY), end: CGPoint(x: 0, y: cap.minY), options: [])
    ctx.restoreGState()
    let line = CGRect(x: cap.minX + 16, y: capY - 4, width: cap.width - 32, height: 8)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 16, color: color(accents[i]).cgColor)
    ctx.setFillColor(color(accents[i]).cgColor); ctx.fill(line)
    ctx.restoreGState()
}
ctx.restoreGState()
// rim
ctx.addPath(bodyPath); ctx.setStrokeColor(color(0x2A2F40).cgColor); ctx.setLineWidth(4); ctx.strokePath()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("icon: \(out)")

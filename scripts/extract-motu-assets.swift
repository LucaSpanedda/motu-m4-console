// Extracts the M Series app icon and the MOTU logo from the locally installed
// MOTU M Series driver app (they are MOTU's artwork: never committed to the repo).
// Usage: swift scripts/extract-motu-assets.swift <outdir>
import AppKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build"
let motuApp = "/Applications/MOTU M Series System Extension.app"
guard let bundle = Bundle(path: motuApp) else {
    FileHandle.standardError.write("MOTU M Series app not found\n".data(using: .utf8)!)
    exit(1)
}

func render(_ name: String, width: Int, to file: String) -> Bool {
    guard let img = bundle.image(forResource: name) else { return false }
    let aspect = img.size.height / max(img.size.width, 1)
    let w = width, h = Int((CGFloat(width) * aspect).rounded())
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: w, height: h)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    img.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else { return false }
    return (try? png.write(to: URL(fileURLWithPath: "\(outDir)/\(file)"))) != nil
}

let okIcon = render("AppIcon", width: 1024, to: "motu_icon_1024.png")
let okLogo = render("motu-logo", width: 460, to: "motu_logo.png")
print("icon: \(okIcon)  logo: \(okLogo)")
exit(okIcon ? 0 : 1)

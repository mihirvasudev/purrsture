// Turns Design/art/icon.png into Resources/AppIcon.icns: macOS squircle with the standard margin and shadow.
// Run from the project folder:  swift Design/art/make-icon.swift
import AppKit

let art = NSImage(contentsOfFile: "Design/art/icon.png")!
let set = NSTemporaryDirectory() + "purrsture.iconset"
try? FileManager.default.removeItem(atPath: set)
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for (pt, scales) in [(16, [1, 2]), (32, [1, 2]), (128, [1, 2]), (256, [1, 2]), (512, [1, 2])] {
    for s in scales {
        let px = pt * s
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let k = CGFloat(px) / 1024
        let body = NSRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k)   // Apple's 824/1024 grid
        let shape = NSBezierPath(roundedRect: body, xRadius: 185 * k, yRadius: 185 * k)
        let shadow = NSShadow(); shadow.shadowBlurRadius = 18 * k; shadow.shadowOffset = NSSize(width: 0, height: -8 * k)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        NSGraphicsContext.current!.saveGraphicsState(); shadow.set(); NSColor(white: 0.9, alpha: 1).setFill(); shape.fill()
        NSGraphicsContext.current!.restoreGraphicsState()
        shape.addClip()
        art.draw(in: body, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let name = s == 1 ? "icon_\(pt)x\(pt).png" : "icon_\(pt)x\(pt)@2x.png"
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(set)/\(name)"))
    }
}
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "wrote Resources/AppIcon.icns" : "iconutil failed")

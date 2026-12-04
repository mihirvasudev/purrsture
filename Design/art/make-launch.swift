// Adds the headline, caption and the cat's line to Design/art/launch.png -> docs/launch.png
// Run from the project folder:  swift Design/art/make-launch.swift
import AppKit

let art = NSImage(contentsOfFile: "Design/art/launch.png")!
let W = 1600.0, H = 900.0
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * 2), pixelsHigh: Int(H * 2), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
art.draw(in: NSRect(x: 0, y: 0, width: W, height: H))

let ink = NSColor(srgbRed: 0x1F / 255.0, green: 0x25 / 255.0, blue: 0x22 / 255.0, alpha: 1)
let slate = NSColor(srgbRed: 0x3E / 255.0, green: 0x5A / 255.0, blue: 0x6B / 255.0, alpha: 1)
let red = NSColor(srgbRed: 0xD2 / 255.0, green: 0x46 / 255.0, blue: 0x2E / 255.0, alpha: 1)
let soft = NSColor(srgbRed: 0x5E / 255.0, green: 0x66 / 255.0, blue: 0x60 / 255.0, alpha: 1)

func draw(_ s: String, font: NSFont, color: NSColor, at p: NSPoint, kern: CGFloat = 0, shadow: Bool = false) {
    var a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .kern: kern]
    if shadow {
        // Misregistered print: a faint red copy offset down-right.
        var s2 = a; s2[.foregroundColor] = red.withAlphaComponent(0.85)
        NSAttributedString(string: s, attributes: s2).draw(at: NSPoint(x: p.x + 4, y: p.y - 4))
    }
    a[.foregroundColor] = color
    NSAttributedString(string: s, attributes: a).draw(at: p)
}

let display = NSFont(name: "AvenirNextCondensed-Heavy", size: 150)!
let display2 = NSFont(name: "AvenirNextCondensed-Heavy", size: 74)!
let mono = NSFont.monospacedSystemFont(ofSize: 17, weight: .bold)
let x = 74.0
draw("Sit up.", font: display, color: ink, at: NSPoint(x: x, y: 560), kern: -2, shadow: true)
draw("The cat is", font: display2, color: slate, at: NSPoint(x: x + 4, y: 478), kern: -0.5)
draw("watching.", font: display2, color: slate, at: NSPoint(x: x + 4, y: 404), kern: -0.5)

// Ruler rule + caption block
ink.setStroke()
let rule = NSBezierPath(); rule.move(to: NSPoint(x: x + 4, y: 372)); rule.line(to: NSPoint(x: x + 380, y: 372)); rule.lineWidth = 2; rule.stroke()
for i in 0...20 {
    let tx = x + 4 + Double(i) * 18.8
    let t = NSBezierPath(); t.move(to: NSPoint(x: tx, y: 372)); t.line(to: NSPoint(x: tx, y: 372 - (i % 10 == 0 ? 14 : (i % 5 == 0 ? 9 : 5)))); t.lineWidth = 1.2; t.stroke()
}
draw("PURRSTURE", font: NSFont.monospacedSystemFont(ofSize: 24, weight: .heavy), color: ink, at: NSPoint(x: x + 4, y: 306), kern: 3)
draw("A POSTURE CAT FOR YOUR MAC", font: mono, color: soft, at: NSPoint(x: x + 4, y: 272), kern: 1.5)
draw("FREE · OPEN SOURCE · ON-DEVICE", font: mono, color: soft, at: NSPoint(x: x + 4, y: 244), kern: 1.5)
draw("github.com/mihirvasudev/purrsture", font: NSFont.monospacedSystemFont(ofSize: 21, weight: .semibold), color: ink, at: NSPoint(x: x + 4, y: 92), kern: 0.3)

// The cat's line inside the empty speech bubble (bubble ≈ x 1278–1540, y-top 250–400 in image coords).
let bubble = NSFont.systemFont(ofSize: 25, weight: .bold)
let para = NSMutableParagraphStyle(); para.alignment = .center; para.lineSpacing = 1
let line = NSAttributedString(string: "Turtle mode detected.\nRetract the head,\nplease.",
                              attributes: [.font: bubble, .foregroundColor: ink, .paragraphStyle: para])
line.draw(in: NSRect(x: 1290, y: H - 395, width: 240, height: 120))

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "docs/launch.png"))
print("wrote docs/launch.png")

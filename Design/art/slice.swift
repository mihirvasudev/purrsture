// Cuts the Codex sprite sheet (4x2 poses on magenta) into transparent PNGs in Resources/cat.
// Run from the project folder:  swift Design/art/slice.swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let names = ["proud", "slouch", "techNeck", "lean", "tooClose", "happy", "asleep", "peek"]
let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: "Design/art/cat-sheet.png") as CFURL, nil)!
let sheet = CGImageSourceCreateImageAtIndex(src, 0, nil)!
let W = sheet.width, H = sheet.height
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(sheet, in: CGRect(x: 0, y: 0, width: W, height: H))
let px = ctx.data!.bindMemory(to: UInt8.self, capacity: W * H * 4)

// Key out magenta: "magenta-ness" = how much red and blue both exceed green.
for i in 0..<(W * H) {
    let r = Double(px[i * 4]), g = Double(px[i * 4 + 1]), b = Double(px[i * 4 + 2])
    let m = min(r, b) - g                     // ~255 on pure magenta, ~0 on neutral or fur
    let a = max(0, min(1, 1 - (m - 60) / 110)) // fully opaque below 60, transparent above 170
    var nr = r, nb = b
    if a < 1 || m > 20 {                       // despill: pull red/blue back towards green on edges
        let spill = max(0, m - 20)
        nr = max(g, r - spill); nb = max(g, b - spill)
    }
    px[i * 4] = UInt8(nr * a); px[i * 4 + 1] = UInt8(g * a); px[i * 4 + 2] = UInt8(nb * a); px[i * 4 + 3] = UInt8(a * 255)
}
let keyed = ctx.makeImage()!
try? FileManager.default.createDirectory(atPath: "Resources/cat", withIntermediateDirectories: true)

let cw = W / 4, ch = H / 2
for (n, name) in names.enumerated() {
    let col = n % 4, row = n / 4
    // Content bounds within the cell (memory rows are top-down).
    var minX = cw, minY = ch, maxX = 0, maxY = 0
    for y in 0..<ch { for x in 0..<cw {
        let gx = col * cw + x, gy = row * ch + y
        if px[(gy * W + gx) * 4 + 3] > 24 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
    } }
    let pad = 6
    let rect = CGRect(x: col * cw + max(0, minX - pad), y: row * ch + max(0, minY - pad),
                      width: min(cw, maxX + pad) - max(0, minX - pad), height: min(ch, maxY + pad) - max(0, minY - pad))
    let crop = keyed.cropping(to: rect)!
    let url = URL(fileURLWithPath: "Resources/cat/\(name).png") as CFURL
    let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, crop, nil)
    CGImageDestinationFinalize(dest)
    print("\(name): \(Int(rect.width))x\(Int(rect.height))")
}

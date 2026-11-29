// The iPhone's icon, drawn rather than exported, from the Mac's own icon
// script (Lun/Icon/icon.swift): the same mark, Lun's wordmark, three letters
// from one round-ended stroke, at the same share of the plate, in the same
// paper and ink. iOS rounds the corners and casts the shadow itself, so the
// plate here is the whole square and has neither.
//
//   swift Icon/icon.swift Sources/Assets.xcassets/AppIcon.appiconset
//
// writes three 1024-pixel pictures — light, dark and tinted, the three looks
// iOS 18 and later ask for — and the catalog's Contents.json.

import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "AppIcon.appiconset")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

/// The wordmark's ink, on a canvas of its own size, y growing downward as in
/// SVG. Copied from the Mac's script as it is.
let canvas = CGSize(width: 143, height: 77)
let pen: CGFloat = 13
/// Its share of the plate's width, as on the Mac.
let markShare: CGFloat = 0.715

/// The wordmark as one outline, its overlaps merged so any fill rule draws it
/// the same.
func wordmark() -> CGPath {
    let h = pen / 2
    let line = CGMutablePath()
    line.move(to: CGPoint(x: h, y: h))
    line.addLine(to: CGPoint(x: h, y: 64 + h))
    line.move(to: CGPoint(x: 26 + h, y: 24 + h))
    line.addLine(to: CGPoint(x: 26 + h, y: 44 + h))
    line.addArc(center: CGPoint(x: 46 + h, y: 44 + h), radius: 20, startAngle: .pi, endAngle: 0, clockwise: true)
    line.addLine(to: CGPoint(x: 66 + h, y: 24 + h))
    line.move(to: CGPoint(x: 66 + h, y: 24 + h))
    line.addLine(to: CGPoint(x: 66 + h, y: 64 + h))
    line.move(to: CGPoint(x: 90 + h, y: 24 + h))
    line.addLine(to: CGPoint(x: 90 + h, y: 64 + h))
    line.move(to: CGPoint(x: 90 + h, y: 44 + h))
    line.addArc(center: CGPoint(x: 110 + h, y: 44 + h), radius: 20, startAngle: .pi, endAngle: 0, clockwise: false)
    line.addLine(to: CGPoint(x: 130 + h, y: 64 + h))
    return line.copy(strokingWithWidth: pen, lineCap: .round, lineJoin: .round, miterLimit: 10)
        .normalized(using: .winding)
}

/// The mark centred on `plate`. AppKit's y grows upward, so the word is
/// turned over on the way in.
func markPath(in plate: NSRect) -> CGPath {
    let scale = plate.width * markShare / canvas.width
    var fit = CGAffineTransform(translationX: plate.midX - canvas.width * scale / 2,
                                y: plate.midY + canvas.height * scale / 2).scaledBy(x: scale, y: -scale)
    return wordmark().copy(using: &fit)!
}

/// One look: the plate's colour and the mark's.
func draw(plate: NSColor, mark: NSColor, pixels: Int) -> Data? {
    // No alpha in the file: the App Store refuses an app icon whose picture
    // has an alpha channel, even one that is opaque everywhere.
    guard let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    let square = NSRect(x: 0, y: 0, width: pixels, height: pixels)
    plate.setFill()
    square.fill()
    mark.setFill()
    NSBezierPath(cgPath: markPath(in: square)).fill()
    NSGraphicsContext.restoreGraphicsState()
    guard let image = context.makeImage() else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
}

let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
let paper = NSColor(srgbRed: 0xF4 / 255, green: 0xEE / 255, blue: 0xE6 / 255, alpha: 1)
let ink = NSColor(srgbRed: 0x17 / 255, green: 0x17 / 255, blue: 0x17 / 255, alpha: 1)

// Light: the Mac's — ink on paper. Dark: turned round, as the Mac's dark
// style is — paper on ink. Tinted: a white mark on black, whose brightness
// iOS tints.
let looks: [(String, NSColor, NSColor)] = [
    ("icon-light.png", paper, ink),
    ("icon-dark.png", ink, paper),
    ("icon-tinted.png", NSColor.black, white),
]
for (name, plate, mark) in looks {
    try draw(plate: plate, mark: mark, pixels: 1024)?.write(to: out.appendingPathComponent(name))
}

let contents = """
{
  "images" : [
    { "filename" : "icon-light.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ],
      "filename" : "icon-dark.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "tinted" } ],
      "filename" : "icon-tinted.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
"""
try contents.write(to: out.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
print("drew: \(out.path)")

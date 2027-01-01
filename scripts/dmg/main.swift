// Draws the picture behind the icons of the disk image. Run it with scripts/make-dmg.sh.
import AppKit

let output = URL(filePath: CommandLine.arguments[1]), name = CommandLine.arguments[2]
let size = CGSize(width: 640, height: 400)

func color(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func picture(scale: CGFloat) -> NSBitmapImageRep {
    let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: scale, y: scale)
    // The Finder writes the names in black or in white, depending on the appearance. On this tone both can be read, 4.5 : 1.
    context.setFillColor(color(0x667889))
    context.fill(CGRect(origin: .zero, size: size))

    // The notch, hanging from the upper edge.
    let notch = CGMutablePath(), left = size.width / 2 - 78, right = size.width / 2 + 78, low = size.height - 28
    notch.move(to: CGPoint(x: left, y: size.height))
    notch.addArc(tangent1End: CGPoint(x: left, y: low), tangent2End: CGPoint(x: right, y: low), radius: 10)
    notch.addArc(tangent1End: CGPoint(x: right, y: low), tangent2End: CGPoint(x: right, y: size.height), radius: 10)
    notch.addLine(to: CGPoint(x: right, y: size.height))
    notch.closeSubpath()
    context.setFillColor(color(0x000000))
    context.addPath(notch)
    context.fillPath()

    // From the app to the folder. The icons stand 215 points below the upper edge.
    let y = size.height - 215
    context.setStrokeColor(color(0xFFFFFF))
    context.setLineWidth(5)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.addLines(between: [CGPoint(x: 286, y: y), CGPoint(x: 354, y: y)])
    context.move(to: CGPoint(x: 336, y: y + 18))
    context.addLines(between: [CGPoint(x: 336, y: y + 18), CGPoint(x: 354, y: y), CGPoint(x: 336, y: y - 18)])
    context.strokePath()

    let text = NSAttributedString(string: "Drag \(name) onto Applications", attributes: [.font: NSFont.systemFont(ofSize: 19, weight: .semibold), .foregroundColor: NSColor.white])
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    text.draw(at: CGPoint(x: (size.width - text.size().width) / 2, y: size.height - 86))
    let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
    bitmap.size = size
    return bitmap
}

// Both resolutions in one file, so it is sharp on every display.
try NSBitmapImageRep.representationOfImageReps(in: [picture(scale: 1), picture(scale: 2)], using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!.write(to: output)

// Writes the app icon in all sizes. Run it with scripts/make-icon.sh.
import AppKit

let folder = URL(filePath: CommandLine.arguments[1])

func color(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func write(pixels: Int, to name: String) throws {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: CGFloat(pixels) / 1024, y: -CGFloat(pixels) / 1024)
    // Apple's icon grid for the Mac: a shape of 824 points in the middle of 1024. The corners are those of the logo's file.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    context.addPath(CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil))
    context.setFillColor(color(BrandMark.ground))
    context.fillPath()
    context.translateBy(x: BrandMark.iconBox.minX, y: BrandMark.iconBox.minY)
    BrandMark.draw(in: context, side: BrandMark.iconBox.width, ink: color(BrandMark.ink))
    let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
    try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
}

var images: [[String: String]] = []
for side in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon-\(side)@\(scale)x.png"
        try write(pixels: side * scale, to: name)
        images.append(["idiom": "mac", "size": "\(side)x\(side)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appending(path: "Contents.json"))

import AppKit

/// The app's logo: the Pinchkin character, from the file "Pinchkin purple app icon.svg". Two plain colours, no gradients.
/// The app icon is drawn from the same code; see `scripts/make-icon.sh`.
public enum BrandMark {
    /// Behind the character.
    public static let ground: UInt32 = 0x9D95EE
    public static let ink: UInt32 = 0xFFFFFF

    /// In the icon file the character's square starts here and is this large, in a picture of 1024 points.
    public static let iconBox = CGRect(x: 182, y: 176, width: 660, height: 660)

    /// Body and leaves, with holes for the eyes, in the coordinates of the file: a square of 360 from (20, 16), y downwards.
    private static func shape() -> CGPath {
        let path = CGMutablePath()
        func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
        }
        path.move(to: CGPoint(x: 196, y: 128))
        curve(200, 108, 186, 92, 166, 82)
        curve(150, 72, 160, 50, 182, 56)
        curve(196, 60, 206, 72, 214, 86)
        curve(218, 64, 232, 42, 256, 40)
        curve(280, 40, 282, 66, 262, 76)
        curve(244, 86, 234, 104, 236, 128)
        curve(304, 142, 352, 196, 354, 260)
        curve(356, 326, 290, 352, 196, 350)
        curve(98, 348, 42, 318, 46, 250)
        curve(50, 180, 112, 130, 196, 128)
        path.closeSubpath()
        for eye in [CGPoint(x: 150, y: 238), CGPoint(x: 232, y: 234)] { path.addEllipse(in: CGRect(x: eye.x - 13, y: eye.y - 13, width: 26, height: 26)) }
        return path
    }

    /// Draws the character into a square whose origin is at the top left. `isTight` leaves out the empty border of the file.
    public static func draw(in context: CGContext, side: CGFloat, ink: CGColor, isTight: Bool = false) {
        context.saveGState()
        defer { context.restoreGState() }
        let box = isTight ? CGRect(x: 45, y: 40, width: 311, height: 311) : CGRect(x: 20, y: 16, width: 360, height: 360)
        context.scaleBy(x: side / box.width, y: side / box.height)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.setFillColor(ink)
        context.addPath(shape())
        context.fillPath(using: .evenOdd)
    }

    /// For the menu bar. macOS gives it the right colour.
    @MainActor public static let menuBarImage: NSImage = {
        let image = NSImage(size: CGSize(width: 18, height: 18), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: context, side: rect.width, ink: .black, isTight: true)
            return true
        }
        image.isTemplate = true
        return image
    }()
}

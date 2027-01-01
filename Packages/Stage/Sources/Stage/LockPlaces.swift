import AppKit
import Collaboration
import LocalAuthentication

/// Where the Stage draws the clock and the user on the lock screen, and where the real password field is.
/// The lock screen draws wallpaper, clock and login into one opaque window, so nothing of it can be shown without the wallpaper around it.
/// The Stage therefore draws clock and user again. Only the field is let through, and it has a dark ground of its own.
/// The clock keeps its proportion on other sizes. The user and the field were measured on a locked screen of macOS 27.2.1 at 1800 x 1169 points
/// and are taken to be as far from the bottom edge on others.
/// Points, with the origin at the bottom left.
struct LockPlaces {
    /// A line of text: its middle and the size of its letters.
    struct Line {
        let middle: CGPoint, size: CGFloat
    }

    let time: Line, date: Line, name: Line, hint: Line
    let picture: CGRect, field: CGRect
    /// Around time and date, and around the user, for the light behind them.
    let clock: CGRect, login: CGRect

    init(size: CGSize) {
        let unit = size.height / 1169
        func line(_ y: CGFloat, _ letters: CGFloat) -> Line { Line(middle: CGPoint(x: size.width / 2, y: y * unit), size: letters * unit) }
        (time, date) = (line(961, 112), line(1045, 25))
        name = Line(middle: CGPoint(x: size.width / 2, y: 105.5), size: 16)
        hint = Line(middle: CGPoint(x: size.width / 2, y: 74.5), size: 13)
        picture = CGRect(x: size.width / 2 - 29, y: 130, width: 58, height: 58)
        field = CGRect(x: size.width / 2 - 80, y: 90, width: 160, height: 28)
        clock = CGRect(x: size.width / 2 - 191 * unit, y: 899 * unit, width: 382 * unit, height: 166 * unit)
        login = CGRect(x: size.width / 2 - 130, y: 62, width: 260, height: 130)
    }

    /// Hours and minutes as the user writes them, without AM and PM, like the lock screen.
    static func time(_ now: Date, _ locale: Locale = .autoupdatingCurrent) -> String { now.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute().locale(locale)) }
    static func date(_ now: Date, _ locale: Locale = .autoupdatingCurrent) -> String { now.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale)) }
}

/// Who is logged in, as the lock screen shows it.
struct LockLogin {
    let picture: CGImage?
    let name: String, hint: String

    /// Asks macOS each time, because Touch ID can be refused until the password was typed. Shows no dialog.
    static func current() -> LockLogin {
        let image = CBUserIdentity(posixUID: getuid(), authority: .local())?.image
        let hasTouchID = LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return LockLogin(picture: image.flatMap(small), name: NSFullUserName(), hint: hasTouchID ? "Touch ID or type your password" : "Type your password")
    }

    /// The picture of macOS can be 2048 pixels wide.
    private static func small(_ image: NSImage) -> CGImage? {
        let side = 216
        guard let whole = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: WordPicture.sRGB, bitmapInfo: WordPicture.pixelOrder) else { return nil }
        context.interpolationQuality = .high
        context.draw(whole, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }
}

/// When the real password field shows through the Stage. macOS puts it where the name stands, as soon as someone types or clicks.
enum LockTyping {
    /// It stays open this long after the last key or click. Whatever is left in the field shows again with the next key.
    static let pause: TimeInterval = 20

    /// `since` is the time since the last key or click, `shown` how long the Stage has been on the lock screen. The keys that locked the Mac do not count.
    static func isOpen(since: TimeInterval, shown: TimeInterval) -> Bool { since < pause && since < shown }

    /// macOS tells only how long ago that was, not which key. Needs no permission.
    static func sinceInput() -> TimeInterval {
        min(CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown), CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown))
    }
}

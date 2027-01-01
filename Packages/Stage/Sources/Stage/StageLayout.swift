import CoreGraphics

/// Places the poster and the words. Points, with the origin at the bottom left.
struct StageLayout: Equatable {
    let poster: CGRect
    let artist: CGPoint
    let title: CGPoint
    let textWidth: CGFloat
    /// Where the current word lands.
    let focus: CGPoint
    let widestWord: CGFloat

    /// Where the current word and the names can be, for the light behind them.
    func words(in size: CGSize) -> CGRect { CGRect(x: focus.x - widestWord / 2, y: focus.y - size.height * 0.09, width: widestWord, height: size.height * 0.18) }
    func names(in size: CGSize) -> CGRect { CGRect(x: title.x, y: title.y, width: textWidth, height: artist.y - title.y + size.height * 0.05) }

    /// With only one of the two on, it stands in the middle.
    init(size: CGSize, showsPoster: Bool = true, showsWords: Bool = true) {
        let side = min(size.height * 0.38, size.width * 0.3)
        let left = showsWords ? size.width * 0.11 : (size.width - side) / 2
        poster = CGRect(x: left, y: size.height * 0.56 - side / 2, width: side, height: side)
        artist = CGPoint(x: left, y: poster.minY - size.height * 0.095)
        title = CGPoint(x: left, y: poster.minY - size.height * 0.13)
        textWidth = size.width * 0.29
        focus = CGPoint(x: size.width * (showsPoster ? 0.68 : 0.5), y: size.height * 0.45)
        widestWord = size.width * (showsPoster ? 0.5 : 0.8)
    }
}

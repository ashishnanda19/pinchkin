import CoreGraphics
import Foundation

/// A file on the shelf, as far as the converter needs to know it.
public struct TrayFile: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let url: URL
    public let picture: CGImage?
    /// A file of the user, and not a copy that only the shelf has.
    public let isOriginal: Bool

    public init(id: UUID, name: String, url: URL, picture: CGImage?, isOriginal: Bool = true) { (self.id, self.name, self.url, self.picture, self.isOriginal) = (id, name, url, picture, isOriginal) }
    public static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.name == b.name && a.url == b.url && a.picture === b.picture }
}

/// The shelf, as the converter and the Transform window see it. They read from it and put their results there.
@MainActor
public struct Tray {
    public let files: () -> [TrayFile]
    /// Takes over a file from a temporary folder. False if the shelf is full.
    public let add: (URL) async -> Bool
    /// Gives items new names, the originals included. Returns the names that did not work.
    public let rename: ([UUID: String]) async -> [String]
    /// Lets the user choose files, which then lie on the shelf.
    public let pick: (_ then: @escaping ([UUID]) -> Void) -> Void

    public init(files: @escaping () -> [TrayFile], add: @escaping (URL) async -> Bool, rename: @escaping ([UUID: String]) async -> [String] = { _ in [] }, pick: @escaping (@escaping ([UUID]) -> Void) -> Void) {
        (self.files, self.add, self.rename, self.pick) = (files, add, rename, pick)
    }
}

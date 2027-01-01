import Core
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Transforms

@MainActor
private final class Table {
    let root = FileManager.default.temporaryDirectory.appending(path: "transform-store-\(UUID().uuidString)")
    var files: [TrayFile] = []
    var taken: [String] = []
    var renamed: [UUID: String] = [:]
    var messages: [String] = []
    var working: [String?] = []
    let settings = AppSettings(defaults: UserDefaults(suiteName: "transform-test-\(UUID().uuidString)")!)

    init() throws {
        try FileManager.default.createDirectory(at: root.appending(path: "taken"), withIntermediateDirectories: true)
        for name in ["a.png", "b.png"] { try add(name) }
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    func add(_ name: String) throws {
        let url = root.appending(path: name), context = try #require(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for x in 0..<300 { for y in stride(from: 0, to: 200, by: 2) { context.setFillColor(red: Double((x * y * 7) % 255) / 255, green: Double(x) / 300, blue: 0.5, alpha: 1); context.fill(CGRect(x: x, y: y, width: 1, height: 2)) } }
        let output = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(output))
        files.append(TrayFile(id: UUID(), name: name, url: url, picture: nil))
    }

    func store() -> TransformStore {
        TransformStore(tray: Tray(files: { self.files }, add: { url in
            self.taken.append(url.lastPathComponent)
            return (try? FileManager.default.moveItem(at: url, to: self.root.appending(path: "taken").appending(path: url.lastPathComponent))) != nil
        }, rename: { self.renamed = $0; return [] }, pick: { _ in }), settings: settings, onWorking: { self.working.append($0) }, onMessage: { self.messages.append($0) })
    }

    func wait(_ done: () -> Bool) async -> Bool {
        for _ in 0..<500 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
        return done()
    }
}

@MainActor
@Suite struct TransformStoreTests {
    @Test func whatItMeasuredIsWhatItSaves() async throws {
        let table = try Table(), store = table.store()
        store.options.quality = 0.3
        store.open(table.files.map(\.id), nil)
        #expect(store.kind == .compress)
        #expect(await table.wait { store.ready != nil })
        let promised = try #require(store.ready).map(\.after)
        #expect(promised.allSatisfy { $0 > 0 } && store.total > promised.reduce(0, +))
        store.start()
        #expect(await table.wait { table.taken.count == 2 && !store.phase.isWorking })
        #expect(table.taken == ["a small.jpg", "b small.jpg"])
        #expect(table.taken.map { TransformEngine.size(table.root.appending(path: "taken").appending(path: $0)) } == promised)
    }

    @Test func aNewChoiceMakesItMeasureAgain() async throws {
        let table = try Table(), store = table.store()
        store.open([table.files[0].id], .compress)
        #expect(await table.wait { store.ready != nil })
        let first = store.ready?.first?.after ?? 0
        store.options.quality = 0.25
        #expect(store.ready == nil)
        #expect(await table.wait { store.ready != nil })
        #expect((store.ready?.first?.after ?? .max) < first)
    }

    @Test func savesNextToTheOriginalWithoutOverwriting() async throws {
        let table = try Table(), store = table.store(), there = table.root.appending(path: "a small.jpg")
        try Data("mine".utf8).write(to: there)
        store.open([table.files[0].id], .compress)
        (store.options.place, store.options.quality) = (.beside, 0.3)
        #expect(await table.wait { store.ready != nil })
        store.start()
        #expect(await table.wait { if case .done = store.phase { true } else { false } })
        #expect(try String(contentsOf: there, encoding: .utf8) == "mine" && FileManager.default.fileExists(atPath: table.root.appending(path: "a small 2.jpg").path) && table.taken.isEmpty)
    }

    @Test func namesCanBeTakenBack() async throws {
        let table = try Table(), store = table.store()
        store.open(table.files.map(\.id), .rename)
        store.options.base = "Trip"
        store.start()
        #expect(await table.wait { table.renamed.count == 2 })
        #expect(Set(table.renamed.values) == ["Trip 1.png", "Trip 2.png"])
        #expect(await table.wait { if case .done = store.phase { true } else { false } })
        store.undoNames()
        #expect(await table.wait { Set(table.renamed.values) == ["a.png", "b.png"] })
    }

    @Test func presetsStay() throws {
        let table = try Table(), store = table.store()
        store.open([table.files[0].id], .resize)
        store.options.side = 640
        store.savePreset(named: "  Small  ")
        store.savePreset(named: " ")
        let again = table.store(), own = try #require(again.presets.last)
        #expect(again.presets.count == TransformPreset.builtIn.count + 1 && own.name == "Small" && own.options.side == 640)
        again.open([table.files[0].id], nil)
        again.use(own)
        #expect(again.kind == .resize && again.preset == own.id)
        again.options.side = 1080
        #expect(again.preset == nil)
        again.removePreset(own.id)
        again.removePreset(TransformPreset.builtIn[0].id)
        #expect(table.store().presets == TransformPreset.builtIn)
    }

    @Test func worksWithoutAWindowAndSaysWhatFailed() async throws {
        let table = try Table(), store = table.store(), broken = table.root.appending(path: "c.png")
        try Data("x".utf8).write(to: broken)
        table.files.append(TrayFile(id: UUID(), name: "c.png", url: broken, picture: nil))
        store.now(table.files.map(\.id), .zip)
        #expect(await table.wait { table.taken == ["Archive.zip"] })
        store.now([table.files[2].id], .cutout)
        #expect(await table.wait { table.messages == ["This file cannot be read"] })
        #expect(table.working.last == .some(nil))
    }
}

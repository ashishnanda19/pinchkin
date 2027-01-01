#if DEBUG
import AppKit
import Core
import Shelf
import Transforms

extension AppDelegate {
    /// What can be done with files, with pictures made for it: names, archive, cut-out, undo, tray and the Transform window.
    func runFilesProbe(write: @escaping (String) -> Void, folder: URL) async {
        func check(_ name: String, _ ok: Bool) { write("\(ok ? "PASS" : "FAIL") \(name)") }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func wait(_ seconds: Double = 5, _ done: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 50) where !done() { await pause(0.02) }
            return done()
        }
        func shot(_ name: String) async { write("SHOT \(name)"); await pause(0.7) }
        func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: name).path) }
        await pause(1.2)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (index, name) in ["Dusk.png", "Coast.png", "Apple.png"].enumerated() { try Self.picture(index).write(to: folder.appending(path: name)) }
            try Data("Notes".utf8).write(to: folder.appending(path: "Notes.txt"))
        } catch { return write("FAIL no test files") }
        notch.show(.files)
        notch.probeHold(true)
        await pause(0.9)
        await shot("empty")
        shelf.add(files: ["Apple.png", "Coast.png", "Dusk.png", "Notes.txt"].map { folder.appending(path: $0) })
        check("four files arrive", await wait { shelf.count == 4 })
        await pause(1)
        await shot("shelf")
        let ids = shelf.files.map(\.id)
        shelf.probeSelect(Set(ids.prefix(2)))
        await pause(0.6)
        await shot("selected")

        dispatcher.send(.shelf(.rename(ids[0])))
        check("the name can be typed", shelf.isRenaming && shelf.probeDraft == "Apple")
        shelf.probeDraft = "Red apple"
        await pause(0.7)
        await shot("renaming")
        await shelf.probeFinish()
        check("the file itself has the new name, with its ending", exists("Red apple.png") && !exists("Apple.png"))
        await pause(0.5)
        await shot("renamed")
        dispatcher.send(.shelf(.undo))
        check("undo gives the old name back", await wait { exists("Apple.png") && !exists("Red apple.png") })
        await pause(0.4)

        shelf.probeSelect(Set(ids.prefix(2)))
        dispatcher.send(.transform(.now(Array(ids.prefix(2)), .zip)))
        check("an archive lands on the shelf", await wait { shelf.probeNames.contains("Archive.zip") })
        dispatcher.send(.transform(.now([ids[0]], .cutout)))
        await pause(0.25)
        await shot("working")
        // The first time on a Mac the model has to be loaded.
        check("so does a cut-out picture", await wait(60) { shelf.probeNames.contains("Apple cutout.png") })
        await pause(0.8)
        await shot("results")
        if let notes = ids.last {
            dispatcher.send(.shelf(.trash([notes])))
            check("a file goes to the Trash", await wait { !exists("Notes.txt") })
            dispatcher.send(.shelf(.undo))
            check("and comes back", await wait { exists("Notes.txt") && shelf.probeNames.contains("Notes.txt") })
        }

        shelf.probeSelect([ids[0]])
        let menu = shelf.probeMenu { _ in }
        write("INFO menu: " + menu.items.map { $0.isSeparatorItem ? "|" : $0.title + ($0.submenu.map { " (" + $0.items.map(\.title).joined(separator: ", ") + ")" } ?? "") }.joined(separator: " · "))
        // While it shows, no task of this thread goes on. Only a timer of the run loop still runs.
        for (delay, act) in [(0.5, { @MainActor in write("SHOT menu") }), (1.4, { @MainActor in menu.cancelTracking() })] {
            RunLoop.main.add(Timer(timeInterval: delay, repeats: false) { _ in MainActor.assumeIsolated { act() } }, forMode: .common)
        }
        menu.popUp(positioning: nil, at: CGPoint(x: 860, y: (NSScreen.screens.first?.frame.maxY ?? 0) - 130), in: nil)

        dispatcher.send(.tray(.show(Array(ids.prefix(3)))))
        check("the tray shows", await wait { trayWindow.window?.isVisible == true && trayWindow.count == 3 })
        await pause(0.9)
        check("it takes no keyboard", trayWindow.window?.isKeyWindow == false)
        await shot("tray pile")
        dispatcher.send(.tray(.expand(true)))
        await pause(0.8)
        check("it opens", trayWindow.isExpanded)
        await shot("tray list")
        for id in ids.prefix(3) { dispatcher.send(.tray(.remove(id))) }
        check("it goes when it is empty", await wait { trayWindow.window == nil })

        let pictures = Array(ids.prefix(3)), before = shelf.count
        dispatcher.send(.transform(.open(pictures, nil)))
        check("the Transform window opens, and the notch makes room", await wait { transform.window?.isVisible == true })
        write("INFO " + transform.probeState)
        check("it measures what will come out", await wait(20) { transform.probeState.contains("bytes") })
        await pause(0.8)
        write("INFO " + transform.probeState)
        await shot("transform compress")
        for kind in [TransformKind.convert, .rotate, .zip, .rename] {
            transform.probeKind(kind)
            await pause(0.8)
            await shot("transform \(kind.rawValue)")
        }
        transform.probeKind(.compress)
        transform.probeQuality(0.5)
        check("it measures again", await wait(20) { transform.probeState.contains("bytes") })
        transform.probeStart()
        check("three results land on the shelf", await wait(20) { transform.probeState.hasPrefix("done") && shelf.count == before + 3 })
        await pause(0.9)
        write("INFO " + transform.probeState)
        await shot("transform done")
        check("the originals are still there", exists("Coast.png") && exists("Dusk.png") && exists("Apple.png"))
        dispatcher.send(.transform(.close))
        check("it closes", await wait { transform.window == nil })
        notch.probeHold(true)
        await pause(1.2)
        await shot("after")
        notch.probeHold(false)
        shelf.removeAll()
    }

    /// Files that come as AirDrop brings them, with the same note on them, into a folder of our own.
    func runArrivalProbe(write: @escaping (String) -> Void, folder: URL) async {
        func check(_ name: String, _ ok: Bool) { write("\(ok ? "PASS" : "FAIL") \(name)") }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func wait(_ seconds: Double = 5, _ done: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 100) where !done() { await pause(0.01) }
            return done()
        }
        func bring(_ index: Int, _ name: String, by program: String) {
            let url = folder.appending(path: name)
            guard let data = try? Self.picture(index), (try? data.write(to: url)) != nil else { return write("FAIL no test file") }
            let note = "0081;\(String(Int(Date.now.timeIntervalSince1970), radix: 16));\(program);\(UUID().uuidString)"
            _ = note.withCString { setxattr(url.path(percentEncoded: false), "com.apple.quarantine", $0, strlen($0), 0, 0) }
        }
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return write("FAIL no folder") }
        await pause(1)
        let ground = ProbeGround(lines: true)
        defer { ground.close() }
        dispatcher.send(.setCatchesAirDrop(true))
        await pause(0.5)
        check("it is on", settings.catchesAirDrop && arrivals.isAllowed)
        // The one of macOS, and then a question of another person.
        tools.probeAllowNotices()
        dispatcher.send(.setHidesAirDropNotice(true))
        await pause(2.5)
        await tools.probeBanner("AirDrop", "AirDrop Complete", "Received a photo", actions: ["Show in Finder", "Close"])
        await pause(0.2)
        check("the notice of macOS is closed", await tools.probeActs() == ["Name:Close"])
        await tools.probeBanner("AirDrop", "AirDrop", "Ana would like to share a photo", isAlert: true, actions: ["Accept", "Decline", "Close"])
        await pause(0.2)
        check("a question of another person stays", await tools.probeActs().count == 1)
        bring(0, "From the browser.png", by: "Safari")
        await pause(1.5)
        check("a download of a browser is left alone", shelf.count == 0 && !arrivalLight.isPlaying)
        // Once for each moment, because a picture of the screen takes its time.
        for (index, moment) in [0.45, 0.72, 0.85, 1.05, 1.4].enumerated() {
            bring(index % 3, "Sent \(index).png", by: "sharingd")
            check("the light comes \(index + 1)", await wait { arrivalLight.isPlaying })
            await pause(moment)
            write("SHOT arrival \(index + 1)")
            check("it ends in the tray \(index + 1)", await wait { trayWindow.count == index + 1 })
            let before = (CACurrentMediaTime(), arrivalLight.drawn)
            await pause(0.3)
            if arrivalLight.isPlaying, index == 1 { write("INFO \(Int(Double(arrivalLight.drawn - before.1) / (CACurrentMediaTime() - before.0))) pictures a second") }
            check("the light is gone again \(index + 1)", await wait { !arrivalLight.isPlaying })
        }
        check("the files are on the shelf and where they were", shelf.count == 5 && FileManager.default.fileExists(atPath: folder.appending(path: "Sent 0.png").path))
        bring(0, "One.png", by: "sharingd")
        bring(1, "Two.png", by: "sharingd")
        bring(2, "Three.png", by: "sharingd")
        _ = await wait { arrivalLight.isPlaying }
        await pause(0.85)
        write("SHOT arrival three")
        check("three at once come together", await wait { trayWindow.count == 8 })
        await pause(1.2)
        // As if AirDrop had sent one. The real one needs a second device.
        for (index, moment) in [0.3, 0.72].enumerated() {
            shelfActions.onSent([folder.appending(path: "Sent 1.png")])
            check("it goes the other way too \(index + 1)", await wait { arrivalLight.isPlaying })
            await pause(moment)
            write("SHOT sending \(index + 1)")
            check("and is gone \(index + 1)", await wait { !arrivalLight.isPlaying })
        }
        check("sending puts nothing into the tray", trayWindow.count == 8)
        dispatcher.send(.setCatchesAirDrop(false))
        bring(0, "Late.png", by: "sharingd")
        await pause(1)
        check("off is off", shelf.count == 8)
        dispatcher.send(.tray(.close))
        shelf.removeAll()
        await pause(0.5)
    }

    /// Pictures that look like something: a sea at dusk, a coast, and an apple on a plain ground.
    private static func picture(_ index: Int) throws -> Data {
        let size = CGSize(width: 1600, height: 1067)
        let image = NSImage(size: size, flipped: false) { all in
            let skies: [[NSColor]] = [[.systemOrange, .systemPink, .systemIndigo], [.systemTeal, .systemCyan, .white], [NSColor(white: 0.93, alpha: 1), NSColor(white: 0.85, alpha: 1)]]
            NSGradient(colors: skies[index])?.draw(in: all, angle: 90)
            if index == 2 {
                NSColor(red: 0.8, green: 0.13, blue: 0.1, alpha: 1).setFill()
                NSBezierPath(ovalIn: CGRect(x: 540, y: 230, width: 520, height: 540)).fill()
                NSColor(red: 0.25, green: 0.5, blue: 0.15, alpha: 1).setFill()
                NSBezierPath(ovalIn: CGRect(x: 800, y: 770, width: 170, height: 80)).fill()
                return true
            }
            NSColor.white.withAlphaComponent(0.9).setFill()
            NSBezierPath(ovalIn: CGRect(x: 1050, y: 640, width: 190, height: 190)).fill()
            for wave in 0..<220 {
                NSColor(calibratedHue: index == 0 ? 0.7 : 0.53, saturation: 0.7, brightness: 0.25 + Double((wave * 37) % 50) / 100, alpha: 0.5).setFill()
                NSBezierPath(rect: CGRect(x: Double((wave * 211) % 1600) - 200, y: Double(wave) * 1.9, width: 480, height: 5)).fill()
            }
            return true
        }
        guard let tiff = image.tiffRepresentation, let data = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}
#endif

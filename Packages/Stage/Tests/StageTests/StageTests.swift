import Core
import CoreGraphics
import DesignSystem
import Foundation
import Metal
import Testing
@testable import Stage

@Suite struct WordTests {
    private let words = WordTimeline.words(from: [LyricLine(time: 1, text: "one two three"), LyricLine(time: 3, text: "four  five")])

    @Test func linesBecomeWordsInOrder() {
        #expect(words.map(\.text) == ["one", "two", "three", "four", "five"])
        #expect(words[0].start == 1 && words[3].start == 3)
        #expect(zip(words, words.dropFirst()).allSatisfy { $0.start < $1.start })
        #expect(words[2].start < 3)
    }

    /// Slow songs fill the time up to the next line. A long break after a line of a quick song does not slow its words down.
    @Test func wordsFollowThePaceOfTheSong() {
        func starts(_ gaps: [Double]) -> [[Double]] {
            var time = 10.0
            let lines = gaps.map { gap in defer { time += gap }; return LyricLine(time: time, text: "la li lu le lo") } + [LyricLine(time: 10 + gaps.reduce(0, +), text: "")]
            let words = WordTimeline.words(from: lines).filter { $0.pauseEnd == nil }
            return stride(from: 0, to: words.count, by: 5).map { i in words[i..<i + 5].map { $0.start - words[i].start } }
        }
        #expect(starts([8, 8, 8, 8, 8]).allSatisfy { $0[4] > 5 && $0[4] < 7 })
        let quick = starts([2.5, 2.5, 2.5, 2.5, 20])
        #expect(quick[0][4] > 1.5 && quick[0][4] < 2.2)
        #expect(quick[4][4] < 5)
    }

    @Test func emptyLinesAndSignsStayWhole() {
        #expect(WordTimeline.words(from: [LyricLine(time: 1, text: "  ")]).isEmpty)
        #expect(WordTimeline.words(from: [LyricLine(time: 1, text: "शाम की रोशनी")]).map(\.text) == ["शाम", "की", "रोशनी"])
    }

    @Test func knownWordTimesAreKept() {
        let line = LyricLine(time: 1, text: "one two a b three", words: [LyricWord(time: 1, text: "one"), LyricWord(time: 1.5, text: "two"), LyricWord(time: 2, text: "a"),
                                                                       LyricWord(time: 2.1, text: "b"), LyricWord(time: 2.6, text: "three")])
        // Two words 0.1 s apart share a step.
        #expect(WordTimeline.words(from: [line]) == [StageWord(text: "one", start: 1), StageWord(text: "two", start: 1.5), StageWord(text: "a b", start: 2), StageWord(text: "three", start: 2.6)])
    }

    @Test func longGapsShowDotsThatEndInTime() {
        let words = WordTimeline.words(from: [LyricLine(time: 12, text: "one"), LyricLine(time: 14, text: ""), LyricLine(time: 15, text: "two"), LyricLine(time: 30, text: "three")])
        #expect(words.map(\.pauseEnd) == [12, nil, nil, 30, nil])
        for index in [0, 3] {
            for calm in [false, true] {
                let flight = WordTimeline.flight(of: index, in: words, isCalm: calm)
                #expect(flight.first?.pose.opacity == 0 && flight.last?.pose.opacity == 0)
                #expect((flight.last?.time ?? 99) <= words[index].pauseEnd! - WordTimeline.lead + 0.001)
                #expect(zip(flight, flight.dropFirst()).allSatisfy { $0.time < $1.time })
            }
        }
    }

    @Test func everyFlightStartsAndEndsUnseen() {
        for calm in [false, true] {
            for index in words.indices {
                let flight = WordTimeline.flight(of: index, in: words, isCalm: calm)
                #expect(flight.first?.pose.opacity == 0 && flight.last?.pose.opacity == 0)
                #expect(zip(flight, flight.dropFirst()).allSatisfy { $0.time < $1.time })
            }
        }
    }

    /// The word is in front and sharp when it is due, and gone soon after the next one.
    @Test func landsOnTime() {
        for index in words.indices.dropLast() {
            let flight = WordTimeline.flight(of: index, in: words)
            let landing = flight.min { abs($0.time - words[index].start - 0.2) < abs($1.time - words[index].start - 0.2) }
            #expect(landing?.pose.scale == 1 && landing?.pose.streak == 0)
            #expect((flight.last?.time ?? 99) <= words[index + 1].start + 0.2)
        }
    }

    /// Very fast lyrics must not break the order of the steps.
    @Test func survivesFastWords() {
        let fast = WordTimeline.words(from: [LyricLine(time: 0, text: "a b c d e f g h"), LyricLine(time: 0.5, text: "i")])
        for index in fast.indices {
            let flight = WordTimeline.flight(of: index, in: fast)
            #expect(zip(flight, flight.dropFirst()).allSatisfy { $0.time < $1.time })
            #expect(flight.first?.pose.opacity == 0)
        }
    }
}

@Suite struct ColorTests {
    private func image(_ colors: [CGColor]) -> CGImage {
        let context = CGContext(data: nil, width: 90, height: 90, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (i, color) in colors.enumerated() {
            context.setFillColor(color)
            context.fill(CGRect(x: i * 90 / colors.count, y: 0, width: 90 / colors.count, height: 90))
        }
        return context.makeImage()!
    }

    @Test func findsTheMainColours() {
        let found = StageColors.pick(from: image([CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1), CGColor(srgbRed: 0.1, green: 0.2, blue: 0.9, alpha: 1),
                                                  CGColor(srgbRed: 0.1, green: 0.8, blue: 0.2, alpha: 1)]))
        let all = [found.first, found.second, found.third]
        #expect(all.contains { $0.x > 0.8 && $0.z < 0.2 })
        #expect(all.contains { $0.z > 0.8 && $0.x < 0.2 })
        #expect(all.contains { $0.y > 0.7 && $0.x < 0.2 })
    }

    @Test func remembersTheColoursOfEachCover() {
        var memory = ColorMemory()
        let other = StageColors.dusk.mixed(with: StageColors(first: .one, second: .one, third: .one), 0.5)
        (memory["a"], memory["b"], memory[nil]) = (.dusk, other, other)
        #expect(memory["a"] == .dusk && memory["b"] == other && memory[nil] == nil)
        for i in 0..<ColorMemory.limit { memory["\(i)"] = .dusk }
        #expect(memory["a"] == nil && memory["\(ColorMemory.limit - 1)"] == .dusk)
    }

    @Test func blackOrWhiteCoversUseTheSignatureColours() {
        #expect(StageColors.pick(from: image([CGColor(gray: 0, alpha: 1)])) == .dusk)
        #expect(StageColors.pick(from: image([CGColor(gray: 1, alpha: 1)])) == .dusk)
    }
}

@Suite struct LetteringTests {
    private let long = "नीलगगनतलविहारिमेघमालिकासुन्दरसन्ध्यादीपप्रकाश"

    @Test func longWordsShrinkAndAreNeverCut() {
        let word = Lettering(long, size: 134, weight: .heavy, widest: 900)
        #expect(!word.isCut && word.shrink < 0.55 && abs(word.width - 900) < 1)
        let short = Lettering("घर", size: 134, weight: .heavy, widest: 900)
        #expect(!short.isCut && short.shrink == 1 && short.width < 900)
    }

    @Test func longTitlesAreCut() {
        let title = Lettering(long + " " + long, size: 24, weight: .medium, widest: 300, smallest: 0.55)
        #expect(title.isCut && title.shrink == 0.55 && title.width <= 300)
    }
}

@Suite struct SmearTests {
    /// The smear must run down from the word, end inside the picture, and leave nothing above it.
    @Test func runsDownwards() throws {
        let context = try #require(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 15, y: 5, width: 10, height: 10))
        let word = try #require(context.makeImage())
        let (image, area) = try #require(WordPicture.stretched(word))
        let bytes = try #require(image.dataProvider?.data as Data?)
        /// Opacity at a height above the word's lower edge, in the middle column.
        func opacity(_ y: Int) -> Int { Int(bytes[((image.height - 1 - (y - Int(area.minY))) * image.width + 20 - Int(area.minX)) * 4 + 3]) }
        #expect(opacity(10) > 30 && opacity(-5) > 30)
        #expect(opacity(18) == 0)
        #expect(opacity(Int(area.minY) + 1) == 0)
    }
}

@MainActor
@Suite struct LightTests {
    /// Runs the real shader and returns brightness per pixel.
    private func draw(surge: Float, glow: Float = 1) throws -> (Int, Int) -> Int {
        let light = try StageLight(), (w, h) = (600, 390)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StageLight.pixelFormat, width: w, height: h, mipmapped: false)
        (descriptor.usage, descriptor.storageMode) = (.renderTarget, .shared)
        let target = try #require(light.device.makeTexture(descriptor: descriptor))
        var scene = StageLight.Scene()
        scene.size = SIMD2(Float(w), Float(h))
        scene.notch = SIMD2(100, 38)
        (scene.first, scene.second, scene.third) = (SIMD4(0.5, 0.5, 0.9, 1), SIMD4(0.9, 0.7, 0.6, 1), SIMD4(0.7, 0.6, 0.8, 1))
        (scene.time, scene.surge, scene.glow) = (20, surge, glow)
        let commands = try #require(light.encode(scene, into: target))
        commands.commit()
        commands.waitUntilCompleted()
        #expect(commands.error == nil)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        target.getBytes(&pixels, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return { x, y in Int(pixels[(y * w + x) * 4]) + Int(pixels[(y * w + x) * 4 + 1]) + Int(pixels[(y * w + x) * 4 + 2]) }
    }

    @Test func edgesGlowAndFlareOnATrackChange() throws {
        let rest = try draw(surge: 0), flare = try draw(surge: 1)
        let ring = stride(from: 40, to: 360, by: 8)
        func sum(_ at: (Int, Int) -> Int, _ x: Int) -> Int { ring.map { at(x, $0) }.reduce(0, +) }
        // At rest the edge stands out from the dark band beside it, and from the brighter middle.
        #expect(sum(rest, 1) > 2 * sum(rest, 60))
        #expect(sum(rest, 1) > sum(rest, 150) * 3 / 2)
        #expect(sum(flare, 14) > sum(rest, 14) * 5 / 4)
        // The user's choice makes it stronger, weaker, or takes it away.
        let strong = try draw(surge: 0, glow: 1.6), weak = try draw(surge: 0, glow: 0.4), none = try draw(surge: 0, glow: 0)
        #expect(sum(strong, 14) > sum(rest, 14) && sum(rest, 14) > sum(weak, 14) && sum(weak, 14) > sum(none, 14))
        #expect(sum(none, 1) < sum(rest, 1) / 2)
        // The light also follows the notch: brighter just below it than further down.
        #expect(rest(300, 40) > rest(300, 90))
    }
}

@Suite struct StageLayoutTests {
    @Test func whatIsLeftStandsInTheMiddle() {
        let size = CGSize(width: 1800, height: 1169)
        #expect(StageLayout(size: size) == StageLayout(size: size, showsPoster: true, showsWords: true))
        #expect(abs(StageLayout(size: size, showsWords: false).poster.midX - 900) < 1)
        let words = StageLayout(size: size, showsPoster: false)
        #expect(words.focus.x == 900 && words.widestWord > StageLayout(size: size).widestWord)
    }
}

@MainActor
@Suite struct DissolveTests {
    private func bytes(_ texture: any MTLTexture) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return pixels
    }

    private func plain(_ color: CGColor) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 50, height: 50, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
        return try #require(context.makeImage())
    }

    /// It must start as the old cover and end as the new one, or the poster would jump. In between, light flows over the edges.
    @Test func startsAndEndsOnTheCovers() throws {
        let light = try StageLight(), dissolve = try PosterDissolve(light: light)
        let red = try #require(try dissolve.canvas(of: plain(CGColor(srgbRed: 0.8, green: 0.1, blue: 0.1, alpha: 1)), note: nil, noteSize: .zero, side: 100, scale: 1))
        let blue = try #require(try dissolve.canvas(of: plain(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.8, alpha: 1)), note: nil, noteSize: .zero, side: 100, scale: 1))
        func draw(_ progress: Float) throws -> [UInt8] {
            let target = try #require(dissolve.canvas(pixels: red.width))
            let melt = PosterDissolve.Melt(side: Float(100 / Double(red.width)), margin: Float(24 / Double(red.width)), progress: progress, time: 3,
                                           first: SIMD4(0.5, 0.5, 0.9, 1), second: SIMD4(0.9, 0.7, 0.6, 1), third: SIMD4(0.7, 0.6, 0.8, 1))
            let commands = try #require(dissolve.encode(melt, from: red, to: blue, into: target))
            commands.commit()
            commands.waitUntilCompleted()
            #expect(commands.error == nil)
            return bytes(target)
        }
        func largest(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0 }
        #expect(red.width == 148)
        #expect(try largest(draw(0), bytes(red)) <= 1)
        #expect(try largest(draw(1), bytes(blue)) <= 1)
        // Close to both ends nothing has moved far yet.
        #expect(try largest(draw(0.002), bytes(red)) < 40)
        let middle = try draw(0.5)
        // Above the cover, inside the margin.
        #expect((0..<148).contains { middle[(18 * 148 + $0) * 4 + 3] > 40 })
        // Colours never exceed their opacity, or macOS would draw them too bright.
        #expect(stride(from: 0, to: middle.count, by: 4).allSatisfy { max(middle[$0], middle[$0 + 1], middle[$0 + 2]) <= middle[$0 + 3] &+ (middle[$0 + 3] < 255 ? 1 : 0) })
    }
}

@MainActor
@Suite struct ReadabilityTests {
    /// Spec: text on the Stage has a contrast of at least 4.5 : 1. Checked behind the words and the names with the brightest
    /// covers there can be, at many moments of the moving light, at its strongest setting and in the flare of a track change.
    @Test func textIsReadableOverEveryCover() throws {
        let light = try StageLight(), (w, h) = (900, 584), size = CGSize(width: w, height: h)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StageLight.pixelFormat, width: w, height: h, mipmapped: false)
        (descriptor.usage, descriptor.storageMode) = (.renderTarget, .shared)
        let target = try #require(light.device.makeTexture(descriptor: descriptor))
        let place = StageLayout(size: size)
        let word = place.words(in: size), names = place.names(in: size), ink = SIMD3(Palette.text.red, Palette.text.green, Palette.text.blue)
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        var worst = ["word": 99.0, "artist": 99.0, "title": 99.0]
        let covers: [[SIMD3<Float>]] = [[SIMD3(0.92, 0.92, 0.92)], [SIMD3(1, 1, 0.1)], [SIMD3(0.1, 1, 1)], [SIMD3(1, 0.8, 0.5), SIMD3(1, 1, 0.2), SIMD3(0.2, 1, 0.3)]]
        for cover in covers {
            for (time, surge) in [(20, 0), (31, 0), (47, 0), (66, 0), (90, 0), (120, 0), (47, 1)] as [(Float, Float)] {
                var scene = StageLight.Scene()
                (scene.size, scene.notch, scene.time, scene.surge, scene.glow) = (SIMD2(Float(w), Float(h)), SIMD2(100, 19), time, surge, 1.6)
                (scene.first, scene.second, scene.third) = (SIMD4(cover[0], 1), SIMD4(cover.count > 1 ? cover[1] : cover[0], 1), SIMD4(cover.last!, 1))
                (scene.words, scene.names, scene.sparks) = (StageLight.area(word, in: size), StageLight.area(names, in: size), 0)
                let commands = try #require(light.encode(scene, into: target))
                commands.commit()
                commands.waitUntilCompleted()
                var pixels = [UInt8](repeating: 0, count: w * h * 4)
                target.getBytes(&pixels, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                func contrast(_ area: CGRect, opacity: Double) -> Double {
                    // Grain touches single pixels, so what counts is an area as small as a stroke of a letter.
                    var least = 99.0
                    for y in stride(from: Int(size.height - area.maxY), to: Int(size.height - area.minY) - 6, by: 6) {
                        for x in stride(from: Int(area.minX), to: Int(min(area.maxX, size.width)) - 6, by: 6) {
                            var back = SIMD3<Double>.zero
                            for dy in 0..<6 { for dx in 0..<6 { let i = ((y + dy) * w + x + dx) * 4; back += SIMD3(Double(pixels[i + 2]), Double(pixels[i + 1]), Double(pixels[i])) / 255 / 36 } }
                            func luminance(_ c: SIMD3<Double>) -> Double { 0.2126 * linear(c.x) + 0.7152 * linear(c.y) + 0.0722 * linear(c.z) }
                            let text = back * (1 - opacity) + ink * opacity
                            least = min(least, (luminance(text) + 0.05) / (luminance(back) + 0.05))
                        }
                    }
                    return least
                }
                worst["word"] = min(worst["word"]!, contrast(word, opacity: 1))
                worst["artist"] = min(worst["artist"]!, contrast(names, opacity: 1))
                worst["title"] = min(worst["title"]!, contrast(names, opacity: 0.72))
            }
        }
        // Text is drawn in this colour, the title fainter.
        for (name, value) in worst { #expect(value >= 4.5, "\(name): \(value)") }
        print("MEASURED", worst)
    }
}

@MainActor
@Suite struct LockScreenTests {
    private func window(_ number: Int, _ owner: String, _ level: Int) -> LockScreenLayer.Listed { .init(number: number, owner: owner, level: level) }

    /// The order that macOS 27.2.1 gave on a locked screen, from front to back.
    @Test func noticesWhenItCouldHideAQuestion() {
        let stage = window(2, "Pinchkin", 2005), screen = window(1, "loginwindow", 2004), background = window(3, "loginwindow", 2001), other = window(4, "Finder", 0)
        let question = window(5, "loginwindow", 2004)
        #expect(!LockScreenLayer.hidesMore(than: 1, behind: [2], in: [stage, screen, background, other]))
        #expect(LockScreenLayer.hidesMore(than: 1, behind: [2], in: [stage, question, screen, background, other]))
        // In front of the Stage it is in nobody's way.
        #expect(!LockScreenLayer.hidesMore(than: 1, behind: [2], in: [question, stage, screen, background, other]))
        #expect(!LockScreenLayer.hidesMore(than: 2, behind: [2], in: [stage, question, screen, background, other]))
        #expect(!LockScreenLayer.hidesMore(than: 1, behind: [2], in: []))
    }

    /// The brightest cover and light. Behind the clock large text needs 3 : 1, behind the name and the fainter hint small text needs 4.5 : 1.
    @Test func theClockAndTheUserAreReadable() throws {
        let light = try StageLight(), (w, h) = (1800, 1169), size = CGSize(width: w, height: h), places = LockPlaces(size: size), white = SIMD4<Float>(1, 1, 1, 1)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StageLight.pixelFormat, width: w, height: h, mipmapped: false)
        (descriptor.usage, descriptor.storageMode) = (.renderTarget, .shared)
        let target = try #require(light.device.makeTexture(descriptor: descriptor))
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b) }
        var least = [99.0, 99.0]
        for time in [Float(20), 47, 90] {
            var scene = StageLight.Scene()
            (scene.size, scene.time, scene.glow, scene.sparks, scene.first, scene.second, scene.third) = (SIMD2(Float(w), Float(h)), time, 1.6, 0, white, white, white)
            (scene.clock, scene.login) = (StageLight.area(places.clock, in: size), StageLight.area(places.login, in: size))
            let commands = try #require(light.encode(scene, into: target))
            commands.commit()
            commands.waitUntilCompleted()
            var pixels = [UInt8](repeating: 0, count: w * h * 4)
            target.getBytes(&pixels, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            #expect(stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 255 }, "nothing of the lock screen shines through")
            for (index, area, opacity) in [(0, places.clock, 1.0), (1, places.login, 0.72)] {
                for y in stride(from: Int(size.height - area.maxY), to: Int(size.height - area.minY), by: 3) {
                    for x in stride(from: Int(area.minX), to: Int(area.maxX), by: 5) {
                        let i = (y * w + x) * 4, (r, g, b) = (Double(pixels[i + 2]) / 255, Double(pixels[i + 1]) / 255, Double(pixels[i]) / 255)
                        func ink(_ text: Double, _ ground: Double) -> Double { text * opacity + ground * (1 - opacity) }
                        least[index] = min(least[index], (luminance(ink(Palette.text.red, r), ink(Palette.text.green, g), ink(Palette.text.blue, b)) + 0.05) / (luminance(r, g, b) + 0.05))
                    }
                }
            }
        }
        #expect(least[0] >= 3 && least[1] >= 4.5)
        print("MEASURED behind the clock and the user", least)
    }

    /// Words of any length, waiting or on their way out, the names and the cover never come near the clock or the user.
    @Test(arguments: [CGSize(width: 1800, height: 1169), CGSize(width: 1470, height: 956), CGSize(width: 2560, height: 1440)])
    func wordsStayBetweenTheClockAndTheUser(size: CGSize) {
        let places = LockPlaces(size: size), words = (0..<12).map { StageWord(text: "word", start: Double($0) * 0.4 + 5) }
        for place in [StageLayout(size: size), StageLayout(size: size, showsPoster: false)] {
            for index in words.indices {
                for key in WordTimeline.flight(of: index, in: words, staysUp: true) where key.pose.opacity > 0 {
                    let y = place.focus.y + key.pose.y * size.height, half = 0.0575 * key.pose.scale * size.height
                    #expect(y - 1.5 * half > places.login.maxY && y + half < places.clock.minY)
                }
            }
        }
        for place in [StageLayout(size: size), StageLayout(size: size, showsWords: false)] {
            #expect(!place.names(in: size).intersects(places.login) && !place.poster.insetBy(dx: -8, dy: -8).intersects(places.clock))
        }
        #expect(places.login.contains(places.picture) && places.login.contains(places.field) && WordTimeline.flight(of: 3, in: words).last?.pose.y == -0.4)
    }

    @Test func opensTheFieldForTyping() {
        #expect(LockTyping.isOpen(since: 0.1, shown: 20) && LockTyping.isOpen(since: 19, shown: 60))
        #expect(!LockTyping.isOpen(since: 20, shown: 60) && !LockTyping.isOpen(since: .infinity, shown: 60))
        // Control-Command-Q locks the Mac just before the Stage comes.
        #expect(!LockTyping.isOpen(since: 1.4, shown: 1))
    }

    /// Open, the whole inside of the field shows and nothing around it. Closed, nothing shows at all.
    @Test func onlyThePasswordFieldIsOpen() throws {
        let light = try StageLight(), (w, h) = (1800, 1169), size = CGSize(width: w, height: h), field = LockPlaces(size: size).field
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StageLight.pixelFormat, width: w, height: h, mipmapped: false)
        (descriptor.usage, descriptor.storageMode) = (.renderTarget, .shared)
        let target = try #require(light.device.makeTexture(descriptor: descriptor))
        for open in [Float(0), 1] {
            var scene = StageLight.Scene()
            (scene.size, scene.time, scene.glow, scene.open) = (SIMD2(Float(w), Float(h)), 20, 1.6, open)
            (scene.first, scene.second, scene.third) = (SIMD4(1, 1, 1, 1), SIMD4(1, 1, 1, 1), SIMD4(1, 1, 1, 1))
            scene.field = StageLight.area(field, in: size)
            let commands = try #require(light.encode(scene, into: target))
            commands.commit()
            commands.waitUntilCompleted()
            var pixels = [UInt8](repeating: 0, count: w * h * 4)
            target.getBytes(&pixels, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            var wrong = 0
            for y in 0..<h {
                for x in 0..<w {
                    let i = (y * w + x) * 4, point = CGPoint(x: Double(x) + 0.5, y: Double(h - y) - 0.5)
                    if max(pixels[i], pixels[i + 1], pixels[i + 2]) > pixels[i + 3] { wrong += 1 }
                    if open == 0 || !field.contains(point) { if pixels[i + 3] != 255 { wrong += 1 } }
                    if open == 1, field.insetBy(dx: field.height / 2, dy: 2).contains(point), pixels[i + 3] != 0 { wrong += 1 }
                }
            }
            #expect(wrong == 0, "open \(open)")
        }
    }

    @Test func knowsTheUser() {
        #expect(LockLogin.current().name == NSFullUserName() && LockLogin.current().hint.contains("password"))
    }

    @Test func theClockReadsLikeTheLockScreen() throws {
        let afternoon = try #require(Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 13, minute: 5)))
        #expect(LockPlaces.time(afternoon, Locale(identifier: "en_IN")) == "1:05")
        #expect(LockPlaces.time(afternoon, Locale(identifier: "en_GB")) == "13:05")
        #expect(LockPlaces.date(afternoon, Locale(identifier: "en_GB")).contains("Friday"))
    }

    /// Fails on a macOS version that no longer has the private functions.
    @Test func theLayerCanBeMade() throws {
        #expect(LockScreenLayer.isAvailable)
        try #require(LockScreenLayer()).remove()
    }
}

import AppKit
import ImageIO
import Testing

@testable import TokenLens

@MainActor struct PetAnimationTests {
    @Test func reduceMotionReusesStaticLayersUntilTheImageOrLayoutChanges() {
        let stage = PetStage()
        let parent = CALayer()
        stage.install(parent)
        let start = stage.present("look", time: 0, clock: 0, gaze: 0, width: 144, height: 158, quiet: true)
        for i in 1...60 {
            let box = stage.present("look", time: Double(i), clock: Double(i), gaze: 0, width: 144, height: 158, quiet: true)
            #expect(box == start)
        }
        #expect(stage.frames == 1)
        stage.present("look", time: 61, clock: 61, gaze: 3, width: 144, height: 158, quiet: true)
        #expect(stage.frames == 2)
        stage.present("look", time: 62, clock: 62, gaze: 3, width: 180, height: 191, quiet: true)
        #expect(stage.frames == 3)
        stage.present("look", time: 63, clock: 63, gaze: 3, width: 180, height: 191)
        #expect(stage.frames == 4)
    }

    @Test func originalAtlasAndInbetweensAreComplete() throws {
        let atlas = PetAtlas.shared
        let originals = atlas.items.compactMap { atlas.original($0.key) }
        #expect(originals.count == 61)
        #expect(atlas.items.count - originals.count == 35)
        #expect(atlas.all.count == 98)
        #expect(Set(atlas.items.map(\.key)).count == 96)
        let look = try #require(atlas.original("look"))
        let portrait = try #require(atlas.original("portrait"))
        #expect(look.frames.count == 16)
        #expect(portrait.frames.first?.sourceHeight == 1281)
        let old = try #require(atlas.original("pounce"))
        #expect(old.frames.map(\.file) == (0..<12).map { "pounce-\($0).png" })
        #expect(abs(old.span - 2.04) < 0.0001)
        #expect(abs(atlas["pounce"].span - PetPounce.span) < 0.0001)
        var checked = Set<String>()
        for dance in originals + Array(atlas.all.values) {
            var start = 0
            for (index, frame) in dance.frames.enumerated() {
                let center = (Double(start) + Double(frame.ms) / 2) / 1000
                let sample = dance.sample(at: center)
                try #require(sample.index == index && abs(sample.progress - 0.5) < 0.00001)
                start += frame.ms
                guard checked.insert(frame.file).inserted else { continue }
                let url = atlas.root.appendingPathComponent(frame.file)
                let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil), "\(frame.file)")
                let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil), "\(frame.file)")
                #expect(image.width == frame.sourceWidth && image.height == frame.sourceHeight)
            }
            #expect(dance.sample(at: dance.span).index == 0)
        }
    }

    @Test func originalSwitchRestoresTheTwelvePounceDrawings() throws {
        let atlas = PetAtlas.shared
        let old = try #require(atlas.original("pounce"))
        let oldFiles = Set(old.frames.map(\.file))
        let newFiles = Set(atlas["pounce"].frames.map(\.file)).subtracting(oldFiles)
        try #require(!newFiles.isEmpty)
        let stage = PetStage()
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: 144, height: 203)
        stage.install(root)
        var now = 0.0
        for plain in [true, false, true] {
            var shown = Set<String>()
            for step in 0..<245 {
                let t = Double(step) / 120
                stage.present("pounce", time: t, clock: now, width: 144, height: 158, plain: plain)
                shown.insert(stage.imageFile)
                now += 1.0 / 120
            }
            if plain {
                #expect(shown == oldFiles)
            } else {
                #expect(!shown.isDisjoint(with: newFiles))
            }
        }
    }

    @Test func artworkAndHandoffsStayVisible() throws {
        let atlas = PetAtlas.shared
        let stage = PetStage()
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: 144, height: 203)
        stage.install(root)
        var stamp = 0.0
        for item in atlas.items {
            for i in 0..<90 {
                let t = Double(i) / 90 * item.span
                let rect = stage.present(item.key, time: t, clock: stamp + t, width: 144, height: 158)
                try #require(rect.intersects(root.bounds) && stage.lift.isFinite)
            }
            #expect(stage.key == item.key)
            #expect(item.frames.contains { $0.file == stage.imageFile })
            stamp += item.span
        }
        #expect(stage.frames == 96 * 90)
        for direction in 0..<16 {
            stage.present("look", time: 0, clock: stamp, gaze: direction, width: 144, height: 158)
            #expect(stage.imageFile == "look-\(direction).png")
            stamp += 0.3
        }
        for story in PetStory.all {
            #expect(story.keys.count == story.words.count)
            #expect(story.keys.allSatisfy { atlas.all[$0] != nil })
        }
    }
    @Test func gestureIsLocalAndStopsOnRealInput() throws {
        let screen = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let box = CGRect(x: -700, y: 100, width: 144, height: 203)
        let hand = CGPoint(x: -760, y: 190)
        func gesture(_ point: CGPoint, _ tug: Bool) -> PetPounce? {
            PetPounce.make(now: 0, box: box, hand: point, screen: screen, scale: 158, speed: 1, tug: tug)
        }
        #expect(gesture(.zero, true) == nil && gesture(CGPoint(x: -580, y: 189), true) == nil)
        #expect(gesture(CGPoint(x: -696, y: 111), true) == nil)
        var passive = try #require(gesture(hand, false))
        var moves = 0
        _ = passive.advance(1.26, pointer: hand, pressed: false, permitted: false) { _ in
            moves += 1
            return true
        }
        #expect(passive.touched && moves == 0)
        var active = try #require(gesture(hand, true))
        var cursor = hand
        for i in 0..<244 {
            let t = Double(i) / 120
            _ = active.advance(t, pointer: cursor, pressed: false, permitted: true) { p in
                cursor = p
                moves += 1
                return true
            }
        }
        #expect(moves > 2 && hypot(cursor.x - hand.x, cursor.y - hand.y) <= 15)
        #expect(active.location(at: PetPounce.span) == box.origin)
        for pressed in [false, true] {
            var stopped = try #require(gesture(hand, true))
            let before = moves
            _ = stopped.advance(
                1.26, pointer: pressed ? hand : CGPoint(x: hand.x + 2, y: hand.y), pressed: pressed,
                permitted: true
            ) { _ in
                moves += 1
                return true
            }
            #expect(stopped.miss != nil && moves == before)
        }
    }
    @Test func steadyIdleAndFeeding() {
        let poses = (0..<120).map {
            PetJoints(key: "idle", clock: Double($0) / 120, phase: Double($0) / 480, still: false, canTurn: true)
        }
        #expect(Set(poses.map(\.neck)).count == 120)
        #expect(Set(poses.map(\.rise)).count == 120)
        #expect(zip(poses, poses.dropFirst()).allSatisfy { abs($0.neck - $1.neck) < 0.001 })
        let quiet = PetJoints(key: "idle", clock: 4.5, phase: 0.25, still: true, canTurn: true)
        #expect(quiet.ear == 0 && quiet.torso == 0 && quiet.rise == 0 && quiet.neck == 0)
        #expect(PetSnack.satiety(value: 50, elapsed: 7200) == 40)
        #expect(PetSnack.satiety(value: 50, elapsed: 720000) == 0)
        #expect(Set((0..<24).map { PetSnack.favorite(hour: $0).id }).count == 6)
    }
}

extension PetAnimationTests {
    @Test func handDrawnFramesNeverShowTwoHandsInTheSameSleeve() {
        let view = CALayer()
        let stage = PetStage()
        stage.install(view)
        for key in ["waving", "think", "pounce", "bonus9-0", "bonus9-2", "bonus2-1"] {
            let duration = PetAtlas.shared[key].span
            var poseCounts = Set<Int>()
            for frame in 0..<Int(duration * 120) {
                let time = Double(frame) / 120
                stage.present(key, time: time, clock: time, width: 144, height: 158, fx: false)
                // Each full character is a layer tree. Loose particle layers can be
                // unhidden while empty and have no children.
                let poses = view.sublayers?.filter {
                    !$0.isHidden && $0.opacity > 0 && $0.sublayers?.isEmpty == false
                } ?? []
                poseCounts.insert(poses.count)
            }
            #expect(poseCounts == [1])
        }
    }
}

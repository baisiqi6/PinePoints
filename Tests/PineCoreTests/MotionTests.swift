import Testing
import PineCore

@Test func treeSwingsAgainstTravelAndOscillatesToRest() {
    var tree = TreeMotion()
    let step = 1.0 / 120
    for _ in 0..<24 {
        tree.update(dt: step, velocityX: 900, accelerationX: 0, hovering: false, pressed: false, animated: true)
    }
    #expect(tree.angle < -0.12)

    var previous = tree.angle
    var crossings = 0
    for _ in 0..<190 {
        tree.update(dt: step, velocityX: 0, accelerationX: 0, hovering: false, pressed: false, animated: true)
        if tree.angle * previous < 0, abs(tree.angle) > 0.001 { crossings += 1 }
        previous = tree.angle
    }
    #expect(crossings >= 3)
    #expect(abs(tree.angle) < 0.02)
}

@Test func releaseOvershootsAndQuietModeSettlesWithoutSwingingBack() {
    var tree = TreeMotion()
    let step = 1.0 / 120
    for _ in 0..<50 {
        tree.update(dt: step, velocityX: 0, accelerationX: 0, hovering: true, pressed: true, animated: true)
    }
    #expect(abs(tree.squash - 0.9) < 0.02)
    #expect(tree.angle > 0)

    var peak = 0.0
    for _ in 0..<28 {
        tree.update(dt: step, velocityX: 0, accelerationX: 0, hovering: false, pressed: false, animated: true)
        peak = max(peak, tree.squash)
    }
    #expect(peak > 1.005)

    var previous = abs(tree.angle)
    for _ in 0..<60 {
        tree.update(dt: step, velocityX: 2_000, accelerationX: 9_000, hovering: true, pressed: true, animated: false)
        #expect(abs(tree.angle) <= previous)
        previous = abs(tree.angle)
    }
    #expect(tree.isAtRest)
}

@Test func sharpBrakingKeepsDirectionAndRespectsCooldown() {
    let dt = 1.0 / 60
    var motion = PointerMotion()
    var x = 0.0
    motion.reset(at: .zero)
    for _ in 0..<12 {
        x += 20
        #expect(motion.sample(.init(x: x, y: 0), dt: dt) == nil)
    }
    let brake = motion.sample(.init(x: x, y: 0), dt: dt)
    #expect((brake?.x ?? 0) > 800)
    for _ in 0..<8 {
        x += 20
        _ = motion.sample(.init(x: x, y: 0), dt: dt)
    }
    #expect(motion.sample(.init(x: x, y: 0), dt: dt) == nil)
    for _ in 0..<25 {
        x += 20
        _ = motion.sample(.init(x: x, y: 0), dt: dt)
    }
    #expect(motion.sample(.init(x: x, y: 0), dt: dt) != nil)
}

@Test func idleAndSmallMotionsDoNotShedSnow() {
    var motion = PointerMotion()
    motion.reset(at: .zero)
    for x in 1...60 {
        #expect(motion.sample(.init(x: Double(x), y: 0), dt: 1.0 / 60) == nil)
    }
    #expect(motion.sample(.init(x: 60, y: 0), dt: 1.0 / 60) == nil)
}

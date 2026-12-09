import Foundation
import Testing
import PineCore

@Test func thirdQualifyingHorizontalReversalWithinWindowActivates() {
    var shake = ShakeLocate()
    runSegments(&shake, points: [.zero, .init(x: 80, y: 5), .zero, .init(x: 80, y: 3)], step: 0.04)
    #expect(shake.snapshot(at: 0.12) == nil)
    shake.sample(.zero, at: 0.16)
    #expect(shake.snapshot(at: 0.16)?.center == .zero)
    #expect((shake.snapshot(at: 0.22)?.scale ?? 1) > 1)
}

@Test func shortSlowDiagonalAndExpiredSegmentsDoNotActivate() {
    for (x, y, step) in [(39.0, 0.0, 0.02), (60, 0, 0.06), (80, 55, 0.04), (400, 0, 0.31)] {
        var shake = ShakeLocate()
        let end = Vector(x: x, y: y)
        runSegments(&shake, points: [.zero, end, .zero, end, .zero, end], step: step)
        #expect(shake.snapshot(at: 5 * step) == nil)
    }
}

@Test func energyDecaysExponentiallyAndStyleCapsAreRespected() {
    var shake = ShakeLocate()
    runSegments(&shake, points: (0..<8).map { .init(x: $0.isMultiple(of: 2) ? 0 : 100, y: 0) }, step: 0.04)
    let energy = shake.energy(at: 0.28)
    #expect(energy > 0)
    #expect(abs(shake.energy(at: 0.53) / energy - exp(-1)) < 0.00001)
    // The visible pose takes 75 ms to catch up with each energy impulse.
    let scale = shake.snapshot(at: 0.36)?.scale ?? 0
    #expect((3...4).contains(scale))
    #expect((shake.snapshot(at: 0.53)?.scale ?? 5) < scale)
}

@Test func shakeSuppressesBrakingUntilThreeHundredMillisecondsAfterFinish() {
    var shake = ShakeLocate()
    shake.triggerPreview(at: .zero, time: 1)
    #expect(shake.suppressesBrake(at: 2))
    #expect(shake.snapshot(at: 2.81) == nil)
    #expect(shake.suppressesBrake(at: 3.09))
    #expect(!shake.suppressesBrake(at: 3.11))

    var motion = PointerMotion()
    for index in 1...8 {
        #expect(motion.sample(.init(x: Double(index * 20), y: 0), dt: 1.0 / 60) == nil)
    }
    #expect(motion.sample(.init(x: 160, y: 0), dt: 1.0 / 60) == nil)
}

@Test func systemOptOutStillAllowsReducedMotionPreview() {
    var shake = ShakeLocate(style: .polarisBeacon)
    shake.configure(style: .polarisBeacon, naturalEnabled: false, reducedMotion: true)
    runSegments(&shake, points: (0..<6).map { .init(x: $0.isMultiple(of: 2) ? 0 : 100, y: 0) }, step: 0.04)
    #expect(shake.snapshot(at: 0.20) == nil)

    let center = Vector(x: 200, y: 180)
    shake.triggerPreview(at: center, time: 1)
    let frame = shake.snapshot(at: 1.3)
    #expect(frame?.center == center)
    #expect(frame?.isPreview == true)
    #expect(frame?.reducedMotion == true)
    #expect(frame?.scale == 3)
    #expect(shake.snapshot(at: 2.81) == nil)

    shake.configure(style: .off, naturalEnabled: true, reducedMotion: false)
    shake.triggerPreview(at: center, time: 4)
    #expect(shake.snapshot(at: 4.3) == nil)
}

@Test func reducedMotionNaturalGestureStillLocatesAndCompletesCooldown() {
    var shake = ShakeLocate(style: .midnightSpotlight)
    shake.configure(style: .midnightSpotlight, naturalEnabled: true, reducedMotion: true)
    let end = Vector(x: 270, y: 0)
    runSegments(&shake, points: [.zero, end, .zero, end, .zero], step: 0.21)

    let active = shake.snapshot(at: 0.92)
    #expect(active?.reducedMotion == true)
    #expect(active?.isPreview == false)
    #expect((active?.scale ?? 0) > 1)
    #expect((active?.scale ?? 3) <= 2.5)
    #expect(shake.snapshot(at: 1.33)?.releaseAge != nil)
    #expect(shake.snapshot(at: 1.85) == nil)
    #expect(shake.suppressesBrake(at: 2.13))
    #expect(!shake.suppressesBrake(at: 2.15))
}

private func runSegments(_ shake: inout ShakeLocate, points: [Vector], step: Double) {
    for (index, point) in points.enumerated() {
        shake.sample(point, at: Double(index) * step)
    }
}

import Testing
import PineCore

@Test func speedContinuouslyBlendsSnowIntoStarsAndComets() {
    let slow = TrailStyle(speed: 40)
    let intermediate = TrailStyle(speed: 300)
    let medium = TrailStyle(speed: 600)
    let fast = TrailStyle(speed: 1_600)
    #expect(slow.snow > 0.9 && slow.comet == 0)
    #expect(intermediate.snow > 0 && intermediate.star > 0 && intermediate.comet == 0)
    #expect(medium.star > medium.snow && medium.star > medium.comet)
    #expect(fast.comet > 0.95)
    #expect(slow.radius > medium.radius && medium.radius > fast.radius)
}

@Test func trailInheritsTravelAndBrakingSheds10To18Flakes() {
    var left = ParticleField(seed: 42)
    var right = ParticleField(seed: 42)
    for _ in 0..<8 {
        left.emitTrail(from: .zero, to: .init(x: -10, y: 0), velocity: .init(x: -600, y: 0), dt: 1.0 / 60)
        right.emitTrail(from: .zero, to: .init(x: 10, y: 0), velocity: .init(x: 600, y: 0), dt: 1.0 / 60)
    }
    #expect(!right.particles.isEmpty && right.particles.count == left.particles.count)
    if let a = left.particles.first, let b = right.particles.first {
        #expect(abs(b.velocity.x - a.velocity.x - 360) < 0.01)
    }

    var shed = ParticleField(seed: 1)
    shed.emitBrake(at: .zero, angle: 0, scale: 1, squash: 1, inherited: .init(x: 700, y: 0))
    #expect((10...18).contains(shed.particles.count))
    #expect(shed.particles.allSatisfy { $0.velocity.x > 0 && $0.style.snow == 1 })
}

@Test func clickPushesRadiallyAndWheelTemporarilyLiftsParticles() {
    var field = ParticleField(seed: 12)
    field.emitMist(at: .init(x: 21, y: 0), amount: 1)
    let before = field.particles
    field.pulse(at: .zero)
    #expect(zip(before, field.particles).allSatisfy { old, new in
        (new.velocity - old.velocity).dot(old.position) > 0
    })
    #expect(field.pulses.first?.center == .zero)

    var ordinary = field
    field.lift()
    field.advance(dt: 0.2) { _, _ in false }
    ordinary.advance(dt: 0.2) { _, _ in false }
    #expect((field.particles.first?.position.y ?? 0) > (ordinary.particles.first?.position.y ?? 0))
    field.advance(dt: 0.35) { _, _ in false }
    let lifted = field.particles.first?.position.y ?? 0
    field.advance(dt: 0.9) { _, _ in false }
    #expect((field.particles.first?.position.y ?? 0) < lifted || field.particles.isEmpty)
    #expect(field.pulses.isEmpty)
}

@Test func particlesAreBoundedAndCanDepositOnlyOnce() {
    var field = ParticleField(seed: 33)
    for _ in 0..<80 {
        field.emitBrake(at: .zero, angle: 0, scale: 1, squash: 1, inherited: .init(x: 700, y: 0))
    }
    let initialCount = field.particles.count
    #expect((1...420).contains(initialCount))
    var landed = 0
    field.advance(dt: 1.0 / 60) { _, _ in landed += 1; return true }
    field.advance(dt: 1.0 / 60) { _, _ in landed += 1; return true }
    #expect(landed == initialCount)
    #expect(field.particles.isEmpty)
}

@Test func sweptMistDispersesWithoutDepositingAgain() {
    var field = ParticleField(seed: 33)
    field.emitMist(at: .zero, amount: 1)
    field.advance(dt: 1.0 / 60) { _, _ in
        Issue.record("Swept mist would re-form the bank")
        return true
    }
    #expect(!field.particles.isEmpty)
    field.advance(dt: 4) { _, _ in false }
    #expect(field.particles.isEmpty)
}

@Test func brakeSnowFavorsSmallFlakesWithOccasionalLargeSlowSpinningFlakes() {
    var field = ParticleField(seed: 42)
    for _ in 0..<40 {
        field.emitBrake(at: .zero, angle: 0, scale: 1, squash: 1, inherited: .zero)
    }
    let flakes = field.particles
    let small = flakes.filter { $0.scale < 0.72 }.count
    let large = flakes.filter { $0.scale > 1.0 }.count
    #expect(small > flakes.count * 3 / 5)
    #expect(large > 0 && large < flakes.count / 5)
    #expect(flakes.allSatisfy { abs($0.spin) <= .pi / 9 })
}

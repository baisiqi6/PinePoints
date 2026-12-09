import Foundation
import Testing
@testable import PineCore

@Test func shortPressesDoNotChargeOrRelease() {
    var lights = ChargeLights()
    #expect(!lights.isPendingOrCharging)
    #expect(lights.snapshot(at: 100) == nil)
    #expect(lights.release(at: 100) == nil)

    for start in [1.0, 1.25] {
        lights.begin(at: .zero, time: start)
        #expect(lights.isPendingOrCharging)
        #expect(lights.snapshot(at: start + 0.379) == nil)
        #expect(lights.release(at: start + 0.379) == nil)
        #expect(!lights.isPendingOrCharging)
    }

    lights.begin(at: .zero, time: 100)
    #expect(lights.snapshot(at: 100.38) == nil)
    #expect(lights.release(at: 100.38) == nil)
    #expect(!lights.isPendingOrCharging)
}

@Test func stationaryHoldLightsAllJewelsInOrder() throws {
    var lights = ChargeLights()
    lights.begin(at: .zero, time: 10)
    let initial = try #require(lights.snapshot(at: 10.381))
    #expect(initial.litCount == 1)
    #expect(initial.charge > 0)
    #expect(abs(initial.chargeAge - 0.001) < 0.000_001)
    #expect(!initial.starReady)

    var counts: [Int] = []
    var lastCharge = 0.0
    for step in 0..<80 {
        let progress = (Double(step) + 0.5) / 80
        let snapshot = try #require(lights.snapshot(at: 10.38 + 1.15 * progress))
        #expect(snapshot.charge >= lastCharge)
        #expect(snapshot.litCount == 1 + step / 10)
        if counts.last != snapshot.litCount { counts.append(snapshot.litCount) }
        lastCharge = snapshot.charge
    }
    #expect(counts == Array(1...8))
    #expect(lights.snapshot(at: 10.38 + 1.15 * 0.959)?.starReady == false)
    #expect(lights.snapshot(at: 10.38 + 1.15 * 0.961)?.starReady == true)

    let full = try #require(lights.snapshot(at: 11.53))
    #expect(full.charge == 1)
    #expect(full.litCount == 8)
    #expect(full.starReady)
    #expect(lights.snapshot(at: 100)?.charge == 1)
    #expect(lights.isPendingOrCharging)
    #expect(lights.release(at: 100) == 1)
    #expect(lights.release(at: 100) == nil)
    #expect(!lights.isPendingOrCharging)
}

@Test func releaseUsesItsTimestampAndClampsTinyBursts() throws {
    var lights = ChargeLights()
    lights.begin(at: .zero, time: 0)
    #expect(lights.release(at: 0.38.nextUp) == 0.05)
    #expect(lights.snapshot(at: 0.40) == nil)

    lights.begin(at: .zero, time: 0)
    let release = lights.release(at: 0.955)
    let partial = try #require(release)
    #expect(abs(partial - 0.5) < 0.000_001)
    #expect(!lights.isPendingOrCharging)
}

@Test func dragBeyondTenPointsCancelsBeforeOrDuringCharge() {
    let origin = Vector(x: 100, y: -50)
    for moveTime in [0.2, 0.9] {
        var lights = ChargeLights()
        lights.begin(at: origin, time: 0)
        lights.move(to: origin + .init(x: 6, y: 8), time: moveTime)
        #expect(lights.isPendingOrCharging)
        lights.move(to: origin + .init(x: 6, y: 8.01), time: moveTime)
        #expect(!lights.isPendingOrCharging)
        lights.move(to: origin, time: 1)
        #expect(lights.snapshot(at: 2) == nil)
        #expect(lights.release(at: 2) == nil)
    }

    var lights = ChargeLights()
    lights.begin(at: origin, time: 0)
    lights.move(to: origin + .init(x: 6, y: 8), time: 0.5)
    #expect(lights.release(at: 2) == 1)
}

@Test func cancelClearsPendingAndChargedHoldsAndAllowsFreshPress() {
    var lights = ChargeLights()
    lights.begin(at: .zero, time: 0)
    lights.cancel()
    #expect(!lights.isPendingOrCharging)
    #expect(lights.release(at: 1) == nil)

    lights.begin(at: .zero, time: 2)
    #expect(lights.snapshot(at: 3) != nil)
    lights.cancel()
    lights.cancel()
    #expect(!lights.isPendingOrCharging)
    #expect(lights.snapshot(at: 3) == nil)
    #expect(lights.release(at: 3) == nil)

    lights.begin(at: .init(x: 90, y: 40), time: 4)
    #expect(lights.snapshot(at: 4.3) == nil)
    #expect(lights.release(at: 5.6) == 1)
}

@Test func chargeBurstScalesItsGoldSparksAndRespectsAvailableCapacity() {
    let tip = Vector(x: 15, y: 60)
    for (charge, count) in [(0.05, 8), (0.5, 16), (1, 24)] {
        var field = ParticleField(seed: 19)
        field.emitChargeBurst(at: tip, charge: charge)
        #expect(field.particles.count == count)
        #expect(field.particles.allSatisfy {
            $0.position == tip && $0.velocity.length > 0 && $0.isChargeSpark && $0.style.snow == 0
        })
    }

    var field = ParticleField(seed: 19)
    for _ in 0..<17 { field.emitChargeBurst(at: tip, charge: 1) }
    #expect(field.particles.count == 408)
    field.emitChargeBurst(at: tip, charge: 1)
    #expect(field.particles.count == 420)
    field.emitChargeBurst(at: tip, charge: 1)
    #expect(field.particles.count == 420)
}

@Test func scaledPulseExpandsItsRingAndIncreasesRadialReachAndImpulse() throws {
    var normal = ParticleField(seed: 12)
    normal.emitMist(at: .init(x: 21, y: 0), amount: 1)
    normal.emitMist(at: .init(x: 96, y: 0), amount: 1)
    normal.emitMist(at: .init(x: 155, y: 0), amount: 1)
    let before = normal.particles
    var partial = normal
    var full = normal
    normal.pulse(at: .zero)
    partial.pulse(at: .zero, strength: 1.65)
    full.pulse(at: .zero, strength: 2.3)

    let click = try #require(normal.pulses.first)
    let half = try #require(partial.pulses.first)
    let charged = try #require(full.pulses.first)
    #expect(click.strength == 1)
    #expect(click.radius == 3)
    #expect(half.radius > click.radius && charged.radius > half.radius)

    for (index, old) in before.enumerated() {
        let clickPush = normal.particles[index].velocity - old.velocity
        let partialPush = partial.particles[index].velocity - old.velocity
        let fullPush = full.particles[index].velocity - old.velocity
        let distance = old.position.length
        if distance < 72 {
            #expect(clickPush.dot(old.position) > 0)
            #expect(abs(clickPush.length - 240 * pow(1 - distance / 72, 1.5)) < 0.000_001)
        } else {
            #expect(clickPush == .zero)
        }
        if distance < 144 {
            #expect(fullPush.dot(old.position) > 0)
            #expect(abs(fullPush.length - 480 * pow(1 - distance / 144, 1.5)) < 0.000_001)
            #expect(fullPush.length > partialPush.length && partialPush.length > clickPush.length)
        } else {
            #expect(fullPush == .zero)
        }
    }

    normal.advance(dt: 0.359) { _, _ in false }
    full.advance(dt: 0.359) { _, _ in false }
    let clickEnd = try #require(normal.pulses.first)
    let fullEnd = try #require(full.pulses.first)
    #expect(abs(clickEnd.radius - 36) < 0.001)
    #expect(abs(fullEnd.radius - 82.8) < 0.001)
    full.advance(dt: 0.002) { _, _ in false }
    #expect(full.pulses.isEmpty)
}

@Test func fullChargeDeepensPressedSquashAndReleaseRestoresIt() {
    var normal = TreeMotion()
    var charged = TreeMotion()
    for _ in 0..<120 {
        normal.update(dt: 1.0 / 60, velocityX: 0, accelerationX: 0, hovering: false, pressed: true, animated: true)
        charged.update(dt: 1.0 / 60, velocityX: 0, accelerationX: 0, hovering: false, pressed: true,
                       animated: true, charge: 1)
    }
    #expect(abs(normal.squash - 0.90) < 0.002)
    #expect(abs(charged.squash - 0.855) < 0.002)
    #expect(charged.isSettled(hovering: false, pressed: true, charge: 1))
    for _ in 0..<120 {
        charged.update(dt: 1.0 / 60, velocityX: 0, accelerationX: 0, hovering: false, pressed: false, animated: true)
    }
    #expect(charged.isAtRest)
    #expect(charged.squash == 1)
}

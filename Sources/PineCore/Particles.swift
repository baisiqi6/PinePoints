import Foundation

public struct TrailStyle {
    public let snow: Double
    public let star: Double
    public let comet: Double
    public let radius: Double

    public init(speed: Double) {
        let snow = 1 - Self.smooth((speed - 75) / 500)
        let comet = Self.smooth((speed - 510) / 1_050)
        self.snow = snow
        self.comet = comet
        star = 1 - snow - comet
        radius = 3.9 * snow + 2.25 * star + 1.4 * comet
    }

    private static func smooth(_ value: Double) -> Double {
        let x = min(1, max(0, value))
        return x * x * (3 - 2 * x)
    }
}

public struct Particle {
    public fileprivate(set) var position: Vector
    public fileprivate(set) var velocity: Vector
    public fileprivate(set) var age = 0.0
    public let life: Double
    public let style: TrailStyle
    public let variant: Int
    public let scale: Double
    public let spin: Double
    public let isMist: Bool
    public let isChargeSpark: Bool

    public var opacity: Double {
        min(1, (life - age) / min(0.8, life * 0.7))
    }

    public var radius: Double { style.radius * scale }
}

public struct LightPulse {
    public let center: Vector
    public let strength: Double
    public fileprivate(set) var age = 0.0
    static let duration = 0.36
    static let maximumStrength = 2.3

    public var progress: Double { min(1, age / Self.duration) }
    public var radius: Double { strength * (3 + 33 * (1 - pow(1 - progress, 2))) }
}

public struct ParticleField {
    public private(set) var particles: [Particle] = []
    public private(set) var pulses: [LightPulse] = []
    private let limit = 420
    private var trailCredit = 0.0
    private var liftTime = 0.0
    private var randomState: UInt64

    public init(seed: UInt64) {
        randomState = seed
        particles.reserveCapacity(limit)
    }

    public mutating func resetTrail() { trailCredit = 0 }

    public mutating func emitTrail(from start: Vector, to end: Vector, velocity: Vector, dt: Double) {
        let speed = velocity.length
        let segment = end - start
        guard segment.length > 0.10, speed > 12 else { return }
        trailCredit += min(dt, 0.07) * (12 + 55 * min(1, speed / 1_200))
        let count = Int(trailCredit)
        guard count > 0 else { return }
        trailCredit -= Double(count)
        let style = TrailStyle(speed: speed)
        for index in 0..<count {
            let position = start + segment * ((Double(index) + 0.5) / Double(count))
            let drift = Vector(x: range(-20, 20), y: range(-25, 9))
            spawn(at: position, velocity: velocity * 0.30 + drift, style: style,
                  scale: flakeScale(0.66, 1.21, snow: style.snow), life: range(1.4, 3.1) * (1 - 0.6 * style.comet))
        }
    }

    public mutating func emitBrake(at tip: Vector, angle: Double, scale: Double, squash: Double, inherited: Vector) {
        let count = 10 + Int(random() * 9)
        let style = TrailStyle(speed: 0)
        for index in 0..<count {
            let tier = index % 3
            let side = index.isMultiple(of: 2) ? 1.0 : -1.0
            let branch = Vector(x: side * (6.0 + Double(tier) * 3.1),
                                y: -(16 + Double(tier) * 6.6) * squash)
            let position = tip + (branch * scale).rotated(by: angle)
            let scatter = Vector(x: side * range(3, 25), y: range(-14, 47))
            spawn(at: position, velocity: inherited * 0.30 + scatter, style: style,
                  scale: flakeScale(0.64, 1.12, snow: 1), life: range(1.0, 2.45))
        }
    }

    public mutating func emitMist(at position: Vector, amount: Double) {
        let count = max(3, min(12, Int(amount * 2.5) + 3))
        let style = TrailStyle(speed: 0)
        for _ in 0..<count {
            let offset = Vector(x: range(-8, 8), y: range(0.4, 2.5))
            let velocity = Vector(x: range(-56, 56), y: range(22, 57))
            spawn(at: position + offset, velocity: velocity, style: style,
                  scale: range(0.40, 1), life: range(0.32, 0.75), mist: true)
        }
    }

    public mutating func pulse(at center: Vector, strength: Double = 1) {
        let strength = min(LightPulse.maximumStrength, max(1, strength))
        let pushScale = 1 + (strength - 1) / (LightPulse.maximumStrength - 1)
        let reach = 72 * pushScale
        for index in particles.indices {
            let offset = particles[index].position - center
            let distance = offset.length
            guard distance > 0.01, distance < reach else { continue }
            let impulse = 240 * pushScale * pow(1 - distance / reach, 1.5)
            particles[index].velocity = particles[index].velocity + offset * (impulse / distance)
        }
        if pulses.count == 12 { pulses.removeFirst() }
        pulses.append(LightPulse(center: center, strength: strength))
    }

    public mutating func emitChargeBurst(at center: Vector, charge: Double) {
        let charge = min(1, max(0, charge))
        let count = min(8 + Int(charge * 16), limit - particles.count)
        let style = TrailStyle(speed: 580)
        for index in 0..<count {
            let angle = 2 * .pi * (Double(index) + range(0, 1)) / Double(count)
            let speed = range(42, 100) * (1 + 0.65 * charge)
            let velocity = Vector(x: cos(angle), y: sin(angle)) * speed
            spawn(at: center, velocity: velocity, style: style, scale: range(0.65, 1.18),
                  life: range(0.35, 0.75), chargeSpark: true)
        }
    }

    public mutating func lift() { liftTime = 0.45 }

    public mutating func seedVortex(around center: Vector) {
        let neighbors = particles.reduce(into: 0) { count, particle in
            if (particle.position - center).length < 400, particle.life - particle.age > 0.22 { count += 1 }
        }
        guard neighbors < 18 else { return }
        for _ in neighbors..<18 {
            let angle = range(0, 2 * .pi)
            let offset = Vector(x: cos(angle), y: sin(angle)) * range(220, 390)
            let style = TrailStyle(speed: range(0, 350))
            spawn(at: center + offset, velocity: offset * -0.65, style: style,
                  scale: flakeScale(0.60, 0.94, snow: style.snow), life: range(0.9, 1.9))
        }
    }

    public mutating func disperseVortex(at center: Vector) {
        for index in particles.indices {
            let offset = particles[index].position - center
            let distance = offset.length
            if distance > 0.01, distance < 145 {
                particles[index].velocity = particles[index].velocity + offset * (210 / distance)
            }
        }
        for index in 0..<18 {
            let angle = Double(index) * .pi / 9
            let direction = Vector(x: cos(angle), y: sin(angle))
            let position = center + direction * range(6, 14)
            let velocity = direction * range(62, 167)
            let style = TrailStyle(speed: range(100, 450))
            spawn(at: position, velocity: velocity, style: style,
                  scale: flakeScale(0.62, 0.98, snow: style.snow), life: range(0.4, 0.85))
        }
        emitMist(at: center, amount: 1.5)
    }

    /// The landing callback returns true when the particle crossed an enabled snow line.
    public mutating func advance(dt: Double, vortex: Vector? = nil, lands: (Vector, Particle) -> Bool) {
        guard dt > 0 else { return }
        for index in pulses.indices { pulses[index].age += dt }
        pulses.removeAll { $0.age >= LightPulse.duration }
        let liftedStep = min(dt, liftTime)
        liftTime -= liftedStep
        let drag = exp(-dt * 1.65)
        let gravity = -83 * (dt - liftedStep) + 114 * liftedStep

        var live = 0
        for index in particles.indices {
            var particle = particles[index]
            particle.age += dt
            guard particle.age < particle.life else { continue }
            let start = particle.position
            let snow = particle.isMist ? 0 : particle.style.snow
            let phase = Double(particle.variant)
            let air = (1 - snow) * 8 * sin(particle.age * 5.5 + phase)
            particle.velocity = particle.velocity * drag + Vector(x: air * dt, y: gravity)
            if let vortex {
                let offset = vortex - start
                let distance = offset.length
                if distance > 0.01, distance < 400 {
                    let tangent = Vector(x: offset.y, y: -offset.x)
                    let flow = offset * (1.65 + 135 / max(20, distance)) + tangent * 1.1
                    particle.velocity = particle.velocity + (flow - particle.velocity) * min(1, dt * 6)
                }
            }
            let drift = (sin(particle.age * 3.1 + phase) - sin((particle.age - dt) * 3.1 + phase)) * 1.25 * snow
            particle.position = start + particle.velocity * dt + Vector(x: drift, y: 0)
            if !particle.isMist, lands(start, particle) { continue }
            particles[live] = particle
            live += 1
        }
        particles.removeLast(particles.count - live)
    }

    private mutating func spawn(
        at position: Vector, velocity: Vector, style: TrailStyle,
        scale: Double, life: Double, mist: Bool = false, chargeSpark: Bool = false
    ) {
        guard particles.count < limit else { return }
        let variant = Int(random() * 14)
        let spinLimit = Double.pi / 9
        let spin = range(-spinLimit, spinLimit)
        particles.append(Particle(position: position, velocity: velocity, life: life,
                                  style: style, variant: variant, scale: scale, spin: spin, isMist: mist,
                                  isChargeSpark: chargeSpark))
    }

    private mutating func flakeScale(_ low: Double, _ high: Double, snow: Double) -> Double {
        let unit = random()
        let snowLow = low - 0.32
        let flake = snowLow + (high - snowLow) * pow(unit, 1.8)
        let ordinary = low + (high - low) * unit
        return ordinary + (flake - ordinary) * snow
    }

    private mutating func range(_ low: Double, _ high: Double) -> Double {
        low + (high - low) * random()
    }

    private mutating func random() -> Double {
        randomState &+= 0x9E3779B97F4A7C15
        var bits = randomState
        bits = (bits ^ (bits >> 30)) &* 0xBF58476D1CE4E5B9
        bits = (bits ^ (bits >> 27)) &* 0x94D049BB133111EB
        bits ^= bits >> 31
        return Double(bits >> 11) / 9_007_199_254_740_992
    }
}

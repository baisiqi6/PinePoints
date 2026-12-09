import Foundation

public struct Vector: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Vector(x: 0, y: 0)
    public var length: Double { hypot(x, y) }

    public static func + (lhs: Self, rhs: Self) -> Self {
        Self(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
    }

    public static func - (lhs: Self, rhs: Self) -> Self {
        Self(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }

    public static func * (lhs: Self, rhs: Double) -> Self {
        Self(x: lhs.x * rhs, y: lhs.y * rhs)
    }

    public func dot(_ other: Self) -> Double {
        x * other.x + y * other.y
    }

    public func rotated(by angle: Double) -> Self {
        let sine = sin(angle)
        let cosine = cos(angle)
        return Self(x: x * cosine - y * sine, y: x * sine + y * cosine)
    }
}

public struct PointerMotion {
    public private(set) var position = Vector.zero
    public private(set) var velocity = Vector.zero
    public private(set) var acceleration = Vector.zero
    private var brakeCooldown = 0.0
    private var runDirection = Vector.zero
    private var runDuration = 0.0

    public init() {}

    public mutating func reset(at point: Vector) {
        position = point
        velocity = .zero
        acceleration = .zero
        brakeCooldown = 0
        runDirection = .zero
        runDuration = 0
    }

    public mutating func sample(_ point: Vector, dt: Double) -> Vector? {
        guard dt > 0 else { return nil }
        let displacement = point - position
        let raw = displacement * (1 / dt)
        let measured = raw.length > 3_000 ? raw * (3_000 / raw.length) : raw
        let previous = velocity
        velocity = previous + (measured - previous) * (1 - exp(-dt / 0.030))
        acceleration = (velocity - previous) * (1 / dt)
        position = point
        brakeCooldown = max(0, brakeCooldown - dt)

        let previousRun = runDuration
        if measured.length < 80 {
            runDuration = 0
        } else if measured.dot(runDirection) >= measured.length * 0.78 {
            runDuration += dt
        } else {
            runDuration = dt
            runDirection = measured * (1 / measured.length)
        }

        let speed = previous.length
        guard brakeCooldown == 0, previousRun >= 0.150, speed > 420,
              measured.dot(previous) / speed < speed * 0.70,
              acceleration.dot(previous) / speed < -4_800 else { return nil }
        brakeCooldown = 0.28
        return previous
    }
}

public struct TreeMotion {
    public private(set) var angle = 0.0
    public private(set) var squash = 1.0
    private var angularVelocity = 0.0
    private var squashVelocity = 0.0

    public init() {}

    public var isAtRest: Bool { isSettled(hovering: false, pressed: false) }

    public func isSettled(hovering: Bool, pressed: Bool, charge: Double = 0) -> Bool {
        let restingAngle = hovering ? 0.10 : 0
        let restingSquash = targetSquash(pressed: pressed, charge: charge)
        return abs(angle - restingAngle) < 0.002 && abs(angularVelocity) < 0.025
            && abs(restingSquash - squash) < 0.002 && abs(squashVelocity) < 0.025
    }

    public mutating func update(
        dt: Double, velocityX: Double, accelerationX: Double,
        hovering: Bool, pressed: Bool, animated: Bool, charge: Double = 0
    ) {
        guard dt > 0 else { return }
        if !animated {
            let remaining = exp(-dt * 13)
            angle *= remaining
            squash = 1 + (squash - 1) * remaining
            angularVelocity = 0
            squashVelocity = 0
        } else {
            let tilt = (hovering ? 0.10 : 0) - velocityX * 0.00027 - accelerationX * 0.000013
            let targetAngle = min(0.42, max(-0.42, tilt))
            let targetSquash = targetSquash(pressed: pressed, charge: charge)
            let steps = max(1, Int(ceil(dt * 120)))
            let h = dt / Double(steps)
            for _ in 0..<steps {
                angularVelocity += ((targetAngle - angle) * 194 - angularVelocity * 5.8) * h
                angle += angularVelocity * h
                squashVelocity += ((targetSquash - squash) * 490 - squashVelocity * 18) * h
                squash += squashVelocity * h
            }
        }

        if isAtRest, !pressed, !hovering || !animated {
            self = TreeMotion()
        }
    }

    private func targetSquash(pressed: Bool, charge: Double) -> Double {
        pressed ? 0.90 - 0.045 * min(1, max(0, charge)) : 1
    }
}

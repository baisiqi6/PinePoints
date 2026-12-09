import Foundation

public struct ChargeLights {
    public static let holdDelay = 0.38
    public static let chargeDuration = 1.15
    public static let dragCancelDistance = 10.0

    public struct Snapshot {
        public let charge: Double
        public let litCount: Int
        public let starReady: Bool
        public let chargeAge: Double
    }

    private var hold: (origin: Vector, beganAt: Double)?

    public init() {}

    public var isPendingOrCharging: Bool { hold != nil }

    public mutating func begin(at point: Vector, time now: Double) {
        hold = (point, now)
    }

    public mutating func move(to point: Vector, time _: Double) {
        if let hold, (point - hold.origin).length > Self.dragCancelDistance { cancel() }
    }

    public mutating func release(at now: Double) -> Double? {
        defer { cancel() }
        return snapshot(at: now).map { max(0.05, $0.charge) }
    }

    public mutating func cancel() { hold = nil }

    public func snapshot(at now: Double) -> Snapshot? {
        guard let hold else { return nil }
        let startsAt = hold.beganAt + Self.holdDelay
        guard now > startsAt else { return nil }
        let age = now - startsAt
        let fullAt = hold.beganAt + (Self.holdDelay + Self.chargeDuration)
        let charge = now >= fullAt ? 1 : min(1, age / Self.chargeDuration)
        return Snapshot(charge: charge, litCount: min(8, 1 + Int(charge * 8)),
                        starReady: charge >= 0.96, chargeAge: age)
    }
}

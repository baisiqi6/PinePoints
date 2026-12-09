import Foundation

public enum TextInputStyle: String, CaseIterable, Sendable {
    case candle, starPin, snowCap, miniCompanion, none
}

/// The crossbar axis gets the full image span when the I-beam is rotated.
public struct BeamClearance: Equatable, Sendable {
    public let halfWidth: Double
    public let halfHeight: Double

    public init(vertical: Bool, width: Double, height: Double, scale: Double) {
        let short = 3 * scale
        let long = ((vertical ? width : height) / 2 + 2) * scale
        halfWidth = vertical ? long : short
        halfHeight = vertical ? short : long
    }
}

public struct TextInputEffect {
    public enum Candle: Equatable, Sendable {
        case flame, smoke, out
    }

    public struct Snapshot: Equatable {
        public let vertical: Bool
        public let opacity: Double
        public let retreat: Double
        public let scatterProgress: Double?
        public let animationTime: Double
        public let animating: Bool
        public let candle: Candle
        public let smokeAge: Double?
        public let tapAge: Double?
        public let releaseAge: Double?
        public let snowAge: Double
    }

    private var observedVertical: Bool?
    private var entered = -Double.infinity
    private var exited = -Double.infinity
    private var lastMove = -Double.infinity
    private var skipsEntry = false
    private var dragging = false
    private var dragTransition = -Double.infinity
    private var retreatFrom = 0.0
    private var tap = -Double.infinity
    private var blown = -Double.infinity
    private var lastFastMove = -Double.infinity
    private var slowed = true
    private var snowStart = -Double.infinity

    public init() {}

    public mutating func observe(_ cursor: CursorKind, at now: Double) {
        let vertical = cursor.textOrientation
        if vertical != nil, observedVertical == nil {
            skipsEntry = now - exited <= 0.300
            entered = now
            lastMove = now
            snowStart = now
            blown = -.infinity
            lastFastMove = -.infinity
            slowed = true
            tap = -.infinity
            if !dragging {
                dragTransition = -.infinity
                retreatFrom = 0
            }
        } else if vertical == nil, observedVertical != nil {
            exited = now
        }
        observedVertical = vertical
    }

    public mutating func moved(at now: Double, speed: Double = 0) {
        lastMove = now
        guard observedVertical != nil else { return }
        if speed < 500 { slowed = true }
        guard speed >= 1_300 else { return }
        if (slowed || now - lastFastMove >= 0.34), now - blown >= 0.30 {
            blown = now
            if !dragging { snowStart = now }
        }
        slowed = false
        lastFastMove = now
    }

    public mutating func setDragging(_ value: Bool, at now: Double) {
        guard dragging != value else { return }
        retreatFrom = retreat(at: now)
        if !value {
            if snowStart.isFinite, dragTransition.isFinite { snowStart += now - max(dragTransition, snowStart) }
            lastMove = now
        }
        dragging = value
        dragTransition = now
    }

    public mutating func clicked(at now: Double) {
        guard observedVertical != nil else { return }
        tap = now
        lastMove = now
        if !dragging { snowStart = now }
    }

    public func snapshot(at now: Double) -> Snapshot? {
        guard let vertical = observedVertical else { return nil }
        let idle = now - lastMove
        let idleFade = smoothUnit((idle - 1.5) / 0.20)
        let time = min(now, lastMove + 1.70)
        let smokeAge = recent(blown, at: now, duration: 0.30)
        let candle: Candle = smokeAge != nil ? .smoke : (!slowed && now - lastFastMove < 0.14 ? .out : .flame)
        let releaseAge = dragging ? nil : recent(dragTransition, at: now, duration: 0.20)
        // The cursor and its adornment appear immediately. Only the entry particles wait.
        let scatter = skipsEntry || dragging ? nil : recent(entered + 0.060, at: now, duration: 0.36)
        return Snapshot(
            vertical: vertical, opacity: idleFade == 1 ? 0.55 : 1 - 0.45 * idleFade,
            retreat: retreat(at: now), scatterProgress: scatter.map { $0 / 0.36 },
            animationTime: time - entered, animating: idle < 1.70 || now - dragTransition < 0.20,
            candle: candle, smokeAge: smokeAge, tapAge: recent(tap, at: now, duration: 0.15),
            releaseAge: releaseAge, snowAge: max(0, (dragging ? min(time, dragTransition) : time) - snowStart)
        )
    }

    private func retreat(at now: Double) -> Double {
        let target = dragging ? 1.0 : 0.0
        return retreatFrom + (target - retreatFrom) * smoothUnit((now - dragTransition) / 0.080)
    }

    private func recent(_ event: Double, at now: Double, duration: Double) -> Double? {
        let age = now - event
        return age >= 0 && age < duration ? age : nil
    }
}

func smoothUnit(_ value: Double) -> Double {
    let fraction = min(1, max(0, value))
    return fraction * fraction * (3 - 2 * fraction)
}

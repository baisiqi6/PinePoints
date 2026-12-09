import Foundation

public enum ShakeLocateStyle: String, CaseIterable, Sendable {
    case snowGlobe, polarisBeacon, snowVortex, midnightSpotlight, off

    public var maximumScale: Double {
        switch self {
        case .snowGlobe: 4
        case .polarisBeacon: 3
        case .snowVortex: 3.2
        case .midnightSpotlight: 2.5
        case .off: 1
        }
    }

    fileprivate var releaseDuration: Double {
        switch self {
        case .snowGlobe: 1.2
        case .polarisBeacon, .midnightSpotlight: 0.60
        case .snowVortex: 0.75
        case .off: 0
        }
    }
}

public struct ShakeLocate {
    public struct Snapshot: Equatable {
        public let style: ShakeLocateStyle
        public let center: Vector
        public let scale: Double
        public let intensity: Double
        public let age: Double
        public let releaseAge: Double?
        public let reversalAge: Double
        public let direction: Double
        public let reducedMotion: Bool
        public let isPreview: Bool
    }

    private var style: ShakeLocateStyle
    private var naturalEnabled = true
    private var reducedMotion = false
    private var point = Vector.zero
    private var pointTime = -Double.infinity
    private var segmentStart = Vector.zero
    private var minY = 0.0
    private var maxY = 0.0
    private var direction = 0.0
    private var peakVX = 0.0
    private var latestVX = 0.0
    private var reversals: [Double] = []
    private var storedEnergy = 0.0
    private var carryLevel = 0.0
    private var energyTime = -Double.infinity
    private var onset: Double?
    private var preview: (center: Vector, start: Double)?
    private var brakeUntil = -Double.infinity

    public init(style: ShakeLocateStyle = .snowGlobe) { self.style = style }

    public mutating func configure(style: ShakeLocateStyle, naturalEnabled: Bool, reducedMotion: Bool) {
        if self.style != style || self.naturalEnabled != naturalEnabled {
            resetGesture()
            if self.style != style { preview = nil }
        }
        self.style = style
        self.naturalEnabled = naturalEnabled
        self.reducedMotion = reducedMotion
    }

    public mutating func triggerPreview(at center: Vector, time now: Double) {
        guard style != .off else { return }
        resetGesture()
        preview = (center, now)
        brakeUntil = max(brakeUntil, now + 1.8 + 0.3)
    }

    public mutating func cancel() {
        resetGesture()
        preview = nil
    }

    public func energy(at now: Double) -> Double {
        storedEnergy * exp(-max(0, now - energyTime) / 0.250)
    }

    public func suppressesBrake(at now: Double) -> Bool { now < brakeUntil }

    public mutating func sample(_ next: Vector, at now: Double) {
        guard naturalEnabled, style != .off else { return }
        if let preview {
            guard now - preview.start >= 1.8 else { return }
            self.preview = nil
        }
        let dt = now - pointTime
        guard dt > 0 else { return }
        let previous = point
        point = next
        pointTime = now
        if dt > 0.60 {
            direction = 0
            peakVX = 0
            latestVX = 0
            segmentStart = next
            minY = next.y
            maxY = next.y
            return
        }

        let dx = next.x - previous.x
        guard abs(dx) >= 0.5 else {
            minY = min(minY, next.y)
            maxY = max(maxY, next.y)
            return
        }
        let sign = dx > 0 ? 1.0 : -1.0
        let vx = dx / dt
        let speed = abs(vx)
        if sign != direction {
            let distance = abs(previous.x - segmentStart.x)
            if direction != 0, distance >= 40, peakVX >= 1_200, maxY - minY <= 0.6 * distance {
                recordReversal(at: now, deltaVX: abs(latestVX - vx))
            }
            direction = sign
            segmentStart = previous
            minY = previous.y
            maxY = previous.y
            peakVX = 0
        }
        peakVX = max(peakVX, speed)
        latestVX = vx
        minY = min(minY, next.y)
        maxY = max(maxY, next.y)
    }

    public func snapshot(at now: Double) -> Snapshot? {
        if let preview {
            let age = now - preview.start
            guard age >= 0, age < 1.8 else { return nil }
            let release = age - (1.8 - style.releaseDuration)
            let level = release >= 0 ? recoil(release) : smoothUnit(age / 0.24)
            return frame(center: preview.center, level: level, age: age,
                         release: release, reversal: age.truncatingRemainder(dividingBy: 0.18),
                         direction: sin(age * 18), preview: true)
        }
        guard let onset else { return nil }
        let reversal = now - energyTime
        let release = reversal - 0.40
        guard release < style.releaseDuration else { return nil }
        let level: Double
        if release >= 0 {
            level = heldLevel(after: 0.40) * recoil(release)
        } else {
            let blend = smoothUnit(reversal / 0.075)
            level = carryLevel + (heldLevel(after: reversal) - carryLevel) * blend
        }
        return frame(center: point, level: level, age: now - onset, release: release,
                     reversal: reversal, direction: direction, preview: false)
    }

    private mutating func recordReversal(at now: Double, deltaVX: Double) {
        reversals.removeAll { now - $0 > 0.60 }
        reversals.append(now)
        if reversals.count > 3 { reversals.removeFirst() }
        let continues = onset != nil && now - energyTime < 0.40 + style.releaseDuration
        carryLevel = snapshot(at: now).map { ($0.scale - 1) / (style.maximumScale - 1) } ?? 0
        storedEnergy = min(60_000, energy(at: now) + deltaVX)
        energyTime = now
        if !continues { onset = reversals.count == 3 ? now : nil }
        if onset != nil { brakeUntil = now + 0.40 + style.releaseDuration + 0.30 }
    }

    private func frame(center: Vector, level: Double, age: Double, release: Double,
                       reversal: Double, direction: Double, preview: Bool) -> Snapshot {
        let fade = release < 0 ? 1 : 1 - smoothUnit(release / style.releaseDuration)
        return Snapshot(style: style, center: center, scale: 1 + (style.maximumScale - 1) * level,
                        intensity: smoothUnit(age / 0.13) * fade, age: age,
                        releaseAge: release >= 0 ? release : nil, reversalAge: reversal,
                        direction: direction, reducedMotion: reducedMotion, isPreview: preview)
    }

    private func heldLevel(after elapsed: Double) -> Double {
        let peak = smoothUnit(storedEnergy / 9_000)
        let decayed = smoothUnit(energy(at: energyTime + elapsed) / 9_000)
        return decayed * 0.70 + peak * 0.30
    }

    private func recoil(_ age: Double) -> Double {
        let progress = age / style.releaseDuration
        if reducedMotion { return 1 - smoothUnit(progress) }
        let t = age * 12
        let envelope = exp(-0.7 * t)
        let frequency = sqrt(1 - 0.7 * 0.7)
        let spring = envelope * abs(cos(t * frequency) + 0.7 / frequency * sin(t * frequency))
        return max(0, spring) * (1 - smoothUnit(progress))
    }

    private mutating func resetGesture() {
        onset = nil
        pointTime = -.infinity
        reversals.removeAll(keepingCapacity: true)
        storedEnergy = 0
        carryLevel = 0
        energyTime = -.infinity
        direction = 0
    }
}

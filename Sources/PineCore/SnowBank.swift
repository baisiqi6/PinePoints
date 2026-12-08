import Foundation

public struct GroundLine: Equatable {
    public let minX: Double
    public let maxX: Double
    public let height: Double
    public let maximumDepth: Double
    private let sweepDistance: Double

    public var width: Double { maxX - minX }

    public init(minX: Double, maxX: Double, bottom: Double, visibleBottom: Double, backingScale: Double) {
        let pixel = 1 / max(1, backingScale)
        self.minX = minX
        self.maxX = maxX
        height = visibleBottom - bottom > 4 ? visibleBottom : bottom + 2 * pixel
        maximumDepth = 4 * pixel
        sweepDistance = 22 * pixel
    }

    public func crossing(from start: Vector, to end: Vector) -> Vector? {
        guard start.y >= height, end.y < height else { return nil }
        let fraction = (start.y - height) / (start.y - end.y)
        let x = start.x + (end.x - start.x) * fraction
        guard x >= minX, x < maxX else { return nil }
        return Vector(x: x, y: height)
    }

    public func sweepRange(from start: Vector, to end: Vector) -> ClosedRange<Double>? {
        let bottom = height - sweepDistance
        let top = height + sweepDistance
        let dy = end.y - start.y
        var t0 = 0.0
        var t1 = 1.0
        if dy == 0 {
            guard (bottom...top).contains(start.y) else { return nil }
        } else {
            let a = (bottom - start.y) / dy
            let b = (top - start.y) / dy
            t0 = max(0, min(a, b))
            t1 = min(1, max(a, b))
            guard t0 <= t1 else { return nil }
        }

        let dx = end.x - start.x
        let x0 = start.x + t0 * dx
        let x1 = start.x + t1 * dx
        let left = max(minX, min(x0, x1))
        let right = min(maxX, max(x0, x1))
        guard left <= right else { return nil }
        return (left - minX)...(right - minX)
    }
}

public struct SnowBank {
    public let cellWidth: Double
    public private(set) var depths: [Double]
    public private(set) var isEmpty = true
    private let maximumDepth: Double

    public init(width: Double, maximumDepth: Double) {
        let count = max(1, Int(ceil(width / 4)))
        cellWidth = max(width, 1) / Double(count)
        depths = Array(repeating: 0, count: count)
        self.maximumDepth = maximumDepth
    }

    public mutating func deposit(at x: Double, amount: Double) {
        guard amount > 0, x >= 0, x <= Double(depths.count) * cellWidth else { return }
        let center = min(depths.count - 1, Int(x / cellWidth))
        for index in max(0, center - 2)...min(depths.count - 1, center + 2) {
            let weight = 1 - Double(abs(index - center)) * 0.32
            depths[index] = min(maximumDepth, depths[index] + amount * weight)
        }
        isEmpty = false
    }

    @discardableResult
    public mutating func sweep(_ path: ClosedRange<Double>) -> Double {
        guard !isEmpty else { return 0 }
        let radius = 16.0
        let first = max(0, Int(floor((path.lowerBound - radius) / cellWidth)))
        let last = min(depths.count - 1, Int(floor((path.upperBound + radius) / cellWidth)))
        guard first <= last else { return 0 }

        var removed = 0.0
        for index in first...last {
            let center = (Double(index) + 0.5) * cellWidth
            let distance = max(path.lowerBound - center, center - path.upperBound, 0)
            let cut = depths[index] * 0.78 * max(0, 1 - distance / radius)
            depths[index] -= cut
            removed += cut
        }
        return removed
    }

    public mutating func melt(dt: Double) {
        guard !isEmpty else { return }
        let loss = maximumDepth * max(0, dt) / 20
        isEmpty = true
        for index in depths.indices {
            depths[index] = max(0, depths[index] - loss)
            if depths[index] > 0 { isEmpty = false }
        }
    }
}

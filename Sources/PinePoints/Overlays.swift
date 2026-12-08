import AppKit
import CoreGraphics
import PineCore

struct TreePose: Equatable {
    let position: Vector
    let angle: Double
    let squash: Double
    let scale: Double
    let opacity: Double
    let hover: Double
    let starRotation: Double

    var bounds: CGRect {
        let radius = 48 * scale
        return CGRect(x: position.x - radius, y: position.y - radius, width: 2 * radius, height: 2 * radius)
    }
}

struct Scene {
    var tree: TreePose?
    var particles: [Particle] = []
    var pulses: [LightPulse] = []
    var isNight = false
}

@MainActor
final class DisplayOverlay {
    let frame: CGRect
    let backingScale: CGFloat
    let window: NSWindow
    let view: SceneView
    private(set) var ground: GroundLine
    private(set) var snow: SnowBank
    private var snowDirty = false

    init(screen: NSScreen, art: TreeArtRenderer) {
        frame = screen.frame
        backingScale = screen.backingScaleFactor
        ground = Self.groundLine(for: screen)
        snow = SnowBank(width: ground.width, maximumDepth: ground.maximumDepth)
        view = SceneView(screenFrame: frame, backingScale: backingScale, art: art)
        window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: nil)
        window.setFrame(frame, display: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.animationBehavior = .none
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.cursorWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.contentView = view
        window.orderFrontRegardless()
    }

    func updateGround(for screen: NSScreen) {
        let next = Self.groundLine(for: screen)
        guard ground != next else { return }
        ground = next
        clearSnow()
    }

    private static func groundLine(for screen: NSScreen) -> GroundLine {
        let frame = screen.frame
        return GroundLine(minX: frame.minX, maxX: frame.maxX, bottom: frame.minY,
                          visibleBottom: screen.visibleFrame.minY, backingScale: screen.backingScaleFactor)
    }

    func present(_ scene: Scene, showSnow: Bool) {
        view.present(scene, snow: showSnow && !snow.isEmpty ? snow : nil, ground: ground, snowDirty: snowDirty)
        snowDirty = false
    }

    func clearSnow() {
        snow = SnowBank(width: ground.width, maximumDepth: ground.maximumDepth)
        snowDirty = true
    }

    func deposit(at x: Double, amount: Double) {
        snow.deposit(at: x - ground.minX, amount: amount)
        snowDirty = true
    }

    func melt(dt: Double) {
        guard !snow.isEmpty else { return }
        snow.melt(dt: dt)
        snowDirty = true
    }

    func sweep(from start: Vector, to end: Vector) -> (position: Vector, amount: Double)? {
        guard !snow.isEmpty, let range = ground.sweepRange(from: start, to: end) else { return nil }
        let removed = snow.sweep(range)
        guard removed > 0 else { return nil }
        snowDirty = true
        return (Vector(x: ground.minX + (range.lowerBound + range.upperBound) / 2, y: ground.height), removed)
    }
}

@MainActor
final class SceneView: NSView {
    private let screenFrame: CGRect
    private let backingScale: CGFloat
    private let art: TreeArtRenderer
    private var scene = Scene()
    private var snow: SnowBank?
    private var snowY = 0.0
    private var snowBounds = CGRect.null
    private let tileSize = 128.0
    private let columnCount: Int
    private let rowCount: Int
    private var effectTiles: [CGRect]
    private var nextTiles: [CGRect]

    init(screenFrame: CGRect, backingScale: CGFloat, art: TreeArtRenderer) {
        self.screenFrame = screenFrame
        self.backingScale = backingScale
        self.art = art
        columnCount = max(1, Int(ceil(screenFrame.width / tileSize)))
        rowCount = max(1, Int(ceil(screenFrame.height / tileSize)))
        effectTiles = Array(repeating: .null, count: columnCount * rowCount)
        nextTiles = effectTiles
        super.init(frame: CGRect(origin: .zero, size: screenFrame.size))
    }

    required init?(coder: NSCoder) { nil }

    override var isOpaque: Bool { false }

    func present(_ scene: Scene, snow: SnowBank?, ground: GroundLine, snowDirty: Bool) {
        if scene.tree != self.scene.tree || scene.isNight != self.scene.isNight
            || !scene.particles.isEmpty || !self.scene.particles.isEmpty
            || !scene.pulses.isEmpty || !self.scene.pulses.isEmpty {
            invalidateEffects(in: scene)
        }
        self.scene = scene
        self.snow = snow
        snowY = ground.height - screenFrame.minY

        let nextSnow = snow == nil ? CGRect.null
            : CGRect(x: 0, y: snowY - 2, width: bounds.width, height: ground.maximumDepth + 4)
        if snowDirty || nextSnow != snowBounds {
            let dirtySnow = snowBounds.union(nextSnow).intersection(bounds)
            if !dirtySnow.isNull { setNeedsDisplay(dirtySnow) }
        }
        snowBounds = nextSnow
    }

    private func invalidateEffects(in scene: Scene) {
        if let tree = scene.tree { markTile(tree.bounds) }
        for particle in scene.particles { markTile(particleBounds(particle)) }
        for pulse in scene.pulses { markTile(pulseBounds(pulse)) }
        for index in effectTiles.indices {
            let dirty = effectTiles[index].union(nextTiles[index])
            if !dirty.isNull { setNeedsDisplay(dirty) }
            effectTiles[index] = nextTiles[index]
            nextTiles[index] = .null
        }
    }

    private func markTile(_ global: CGRect) {
        let rect = localRect(global).intersection(bounds)
        guard !rect.isEmpty else { return }
        let minCol = max(0, min(columnCount - 1, Int(floor(rect.minX / tileSize))))
        let maxCol = max(0, min(columnCount - 1, Int(floor(rect.maxX / tileSize))))
        let minRow = max(0, min(rowCount - 1, Int(floor(rect.minY / tileSize))))
        let maxRow = max(0, min(rowCount - 1, Int(floor(rect.maxY / tileSize))))
        for row in minRow...maxRow {
            let tileY = Double(row) * tileSize
            let rowBase = row * columnCount
            for col in minCol...maxCol {
                let tileRect = CGRect(x: Double(col) * tileSize, y: tileY, width: tileSize, height: tileSize)
                let clipped = rect.intersection(tileRect)
                guard !clipped.isEmpty else { continue }
                nextTiles[rowBase + col] = nextTiles[rowBase + col].union(clipped)
            }
        }
    }

    private func localRect(_ global: CGRect) -> CGRect {
        global.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.clear(dirtyRect)
        if let snow, needsToDraw(snowBounds) { drawSnow(snow, in: c) }

        guard effectTiles.contains(where: { !$0.isNull && needsToDraw($0) }) else { return }
        let atlas = art.atlas(scale: backingScale)
        c.saveGState()
        c.translateBy(x: -screenFrame.minX, y: -screenFrame.minY)
        for particle in scene.particles where needsToDraw(localRect(particleBounds(particle))) {
            drawParticle(particle, in: c, atlas: atlas)
        }
        for pulse in scene.pulses where needsToDraw(localRect(pulseBounds(pulse))) {
            drawPulse(pulse, in: c)
        }
        if let tree = scene.tree, needsToDraw(localRect(tree.bounds)) {
            drawTree(tree, in: c, art: scene.isNight ? atlas.night : atlas.day)
        }
        c.restoreGState()
    }

    private func particleBounds(_ particle: Particle) -> CGRect {
        let tail = particle.style.comet > 0 ? min(18, particle.velocity.length * 0.035) + 2 : 0
        let radius = max(particle.isMist ? 8 * particle.scale : 2 * particle.radius, tail) + 1
        return CGRect(x: particle.position.x - radius, y: particle.position.y - radius,
                      width: 2 * radius, height: 2 * radius)
    }

    private func pulseBounds(_ pulse: LightPulse) -> CGRect {
        let radius = pulse.radius + 3
        return CGRect(x: pulse.center.x - radius, y: pulse.center.y - radius, width: radius * 2, height: radius * 2)
    }

    private func drawTree(_ tree: TreePose, in c: CGContext, art: TreeArtRenderer.Art) {
        c.saveGState()
        c.translateBy(x: tree.position.x, y: tree.position.y)
        c.scaleBy(x: tree.scale, y: tree.scale)
        c.saveGState()
        c.rotate(by: tree.angle)
        c.scaleBy(x: 1, y: tree.squash)
        art.tree.draw(in: c, opacity: tree.opacity)
        c.restoreGState()
        art.hover.draw(in: c, opacity: tree.opacity * tree.hover)
        // Rotation pivots at the very first point of the star, the click hotspot.
        c.rotate(by: tree.starRotation)
        art.star.draw(in: c, opacity: tree.opacity)
        c.restoreGState()
    }

    private func drawParticle(_ p: Particle, in c: CGContext, atlas: TreeArtRenderer.Atlas) {
        let alpha = p.opacity
        c.saveGState()
        c.translateBy(x: p.position.x, y: p.position.y)
        if p.isMist {
            c.scaleBy(x: p.scale * 0.95, y: p.scale * 0.68)
            atlas.mist.draw(in: c, opacity: alpha * 0.52)
        } else {
            if p.style.comet > 0 {
                let speed = p.velocity.length
                if speed > 1 {
                    let tail = p.velocity * (-min(18, speed * 0.035) / speed)
                    c.setLineCap(.round)
                    let weights: [(Double, Double, Double)] = [(1, 0.18, 1.5), (0.58, 0.48, 0.8)]
                    for (length, opacity, width) in weights {
                        c.setStrokeColor(art.sparkleColor.copy(alpha: alpha * p.style.comet * opacity)!)
                        c.setLineWidth(width * p.scale)
                        c.move(to: .zero)
                        c.addLine(to: CGPoint(x: tail.x * length, y: tail.y * length))
                        c.strokePath()
                    }
                }
                let scale = p.radius / 3.15
                c.saveGState()
                c.scaleBy(x: scale, y: scale)
                atlas.comet.draw(in: c, opacity: p.style.comet * alpha)
                c.restoreGState()
            }
            c.rotate(by: p.age * p.spin + Double(p.variant) * 0.43)
            let scale = p.radius / 5.3
            c.scaleBy(x: scale, y: scale)
            atlas.flakes[p.variant].draw(in: c, opacity: p.style.snow * alpha)
            atlas.sparkle.draw(in: c, opacity: p.style.star * alpha)
        }
        c.restoreGState()
    }

    private func drawPulse(_ pulse: LightPulse, in c: CGContext) {
        let radius = pulse.radius
        let alpha = pow(1 - pulse.progress, 1.6)
        let circle = CGRect(x: pulse.center.x - radius, y: pulse.center.y - radius,
                            width: radius * 2, height: radius * 2)
        c.setStrokeColor(art.sparkleColor.copy(alpha: alpha * 0.44)!)
        c.setLineWidth(2.2)
        c.strokeEllipse(in: circle)
        c.setStrokeColor(CGColor(red: 1, green: 0.94, blue: 0.75, alpha: alpha * 0.85))
        c.setLineWidth(0.72)
        c.strokeEllipse(in: circle)
    }

    private func drawSnow(_ snow: SnowBank, in c: CGContext) {
        let baseline = snowY
        let width = snow.cellWidth
        let path = CGMutablePath()
        var start: Int?
        for index in 0...snow.depths.count {
            if index < snow.depths.count, snow.depths[index] > 0.022 {
                if start == nil { start = index }
                continue
            }
            guard let first = start else { continue }
            path.move(to: CGPoint(x: Double(first) * width, y: baseline))
            for cell in first..<index {
                let middle = (Double(cell) + 0.5) * width
                let neighbor = cell + 1 < index ? snow.depths[cell + 1] : 0
                let edge = cell + 1 < index ? (snow.depths[cell] + neighbor) / 2 : 0
                path.addQuadCurve(to: CGPoint(x: middle + width / 2, y: baseline + edge),
                                  control: CGPoint(x: middle, y: baseline + snow.depths[cell]))
            }
            path.closeSubpath()
            start = nil
        }

        c.saveGState()
        c.addPath(path)
        c.setFillColor(CGColor(red: 0.91, green: 0.97, blue: 1, alpha: 0.95))
        c.setStrokeColor(CGColor(red: 0.30, green: 0.54, blue: 0.69, alpha: 0.43))
        c.setLineWidth(0.75 / backingScale)
        c.setLineJoin(.round)
        c.drawPath(using: .fillStroke)
        c.restoreGState()
    }
}

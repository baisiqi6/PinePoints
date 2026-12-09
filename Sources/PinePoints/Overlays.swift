import AppKit
import PineCore

struct TreePose: Equatable {
    let position: Vector
    var angle: Double
    let squash: Double
    let scale: Double
    let opacity: Double
    let hover: Double
    var charge = 0.0
    var litCount = 0
    var starReady = false
    var chargeAge = 0.0

    func point(_ offset: Vector) -> Vector {
        position + (Vector(x: offset.x, y: offset.y * squash) * scale).rotated(by: angle)
    }
}

struct TextPose: Equatable {
    var cursor: Vector
    let clearance: BeamClearance
    var scale: Double
    let style: TextInputStyle
    let effect: TextInputEffect.Snapshot
    let lean: Double
    var companion: Vector
    var drawsBeam: Bool
    var allowsSparks: Bool
    var angle = 0.0
    var opacity = 1.0
}

struct CustomPointerSpec: Equatable {
    struct Jewel: Equatable {
        let position: Vector
        let color: SIMD3<Float>
    }

    let height: Double
    let accentCenter: Vector
    let globeCenter: Vector
    let jewels: [Jewel]
    let miniCompanionUsesDefaultTree: Bool

    init(pointer: PackPointer) {
        height = pointer.height
        let globe = pointer.globeCenter ?? NormalizedPoint(x: 0, y: -0.5)
        accentCenter = Vector(x: pointer.accentCenter.x, y: pointer.accentCenter.y) * pointer.height
        globeCenter = Vector(x: globe.x, y: globe.y) * pointer.height
        jewels = (pointer.jewels ?? []).sorted { $0.y < $1.y }.map { jewel in
            Jewel(position: Vector(x: jewel.x, y: jewel.y) * pointer.height,
                  color: SIMD3(Float(jewel.color[0]), Float(jewel.color[1]), Float(jewel.color[2])))
        }
        miniCompanionUsesDefaultTree = pointer.miniCompanionUsesDefaultTree ?? false
    }
}

struct Scene {
    var tree: TreePose?
    var text: TextPose?
    var customPointer: CustomPointerSpec? = nil
    var beamExclusion: CGRect?
    var locate: ShakeLocate.Snapshot?
    var particles: [Particle] = []
    var pulses: [LightPulse] = []
    var isNight = false
    var isPixel = false
    var time = 0.0
}

@MainActor
final class DisplayOverlay {
    let frame: CGRect
    let backingScale: CGFloat
    let window: NSWindow
    private let view: MetalOverlayView
    private(set) var ground: GroundLine
    private(set) var snow: SnowBank
    private var snowDirty = true
    private(set) var submittedTextBeam: Vector?
    private(set) var submittedTree: Vector?

    init(screen: NSScreen, renderer: MetalRenderer) {
        frame = screen.frame
        backingScale = screen.backingScaleFactor
        ground = Self.groundLine(for: screen)
        snow = SnowBank(width: ground.width, maximumDepth: ground.maximumDepth)
        view = MetalOverlayView(screenFrame: frame, backingScale: backingScale, renderer: renderer)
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

    var needsFrame: Bool { view.needsFrame }

    func present(_ scene: Scene, showSnow: Bool) {
        // Keep the last submitted cursor if the renderer could not acquire a frame this time.
        if view.present(scene, snow: showSnow && !snow.isEmpty ? snow : nil, ground: ground, snowDirty: snowDirty) {
            submittedTextBeam = scene.text.flatMap { text in
                text.drawsBeam && text.opacity > 0.05 && view.hasContent && contains(text.cursor)
                    ? text.cursor : nil
            }
            submittedTree = scene.tree.flatMap { tree in
                tree.opacity > 0.05 && view.hasContent && contains(tree.position)
                    ? tree.position : nil
            }
        }
        snowDirty = false
    }

    private func contains(_ point: Vector) -> Bool {
        frame.contains(CGPoint(x: point.x, y: point.y))
    }

    func clearSnow() {
        guard !snow.isEmpty else { return }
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

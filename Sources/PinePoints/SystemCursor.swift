import AppKit
import CoreGraphics
import Darwin
import OSLog
import PineCore
import QuartzCore

@MainActor
final class SystemCursorClassifier {
    private let classifier: CursorClassifier

    init() {
        classifier = CursorClassifier(arrow: Self.signature(NSCursor.arrow),
                                      hand: Self.signature(NSCursor.pointingHand),
                                      beams: [Self.signature(NSCursor.iBeam),
                                              Self.signature(NSCursor.iBeamCursorForVerticalLayout)])
    }

    func beamGeometry(vertical: Bool, scale: Double) -> (offset: Vector, clearance: BeamClearance) {
        let beam = Self.signature(vertical ? NSCursor.iBeamCursorForVerticalLayout : NSCursor.iBeam)
        let offset = Vector(x: beam.width / 2 - beam.hotX, y: beam.hotY - beam.height / 2) * scale
        return (offset, BeamClearance(vertical: vertical, width: beam.width, height: beam.height, scale: scale))
    }

    func classify() -> CursorKind {
        classifier.classify(NSCursor.currentSystem.map(Self.signature))
    }

    private static func signature(_ cursor: NSCursor) -> CursorSignature {
        let size = cursor.image.size
        let tip = cursor.hotSpot
        return CursorSignature(width: size.width, height: size.height, hotX: tip.x, hotY: tip.y)
    }
}

@MainActor
final class CursorVisibilityController {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias GetScale = @convention(c) (Int32, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32

    private let log = Logger(subsystem: "app.pinepoints.macos", category: "cursor")
    private var skyLight: UnsafeMutableRawPointer?
    private var connection: Int32 = 0
    private var getScale: GetScale?
    private var ownership = CursorOwnership()
    private(set) var canHide = false

    init() {
        let path = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
        guard let library = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { return }
        skyLight = library
        guard let connectionSymbol = dlsym(library, "SLSMainConnectionID") else { return }
        connection = unsafeBitCast(connectionSymbol, to: MainConnection.self)()
        if let scaleSymbol = dlsym(library, "SLSGetCursorScale") {
            getScale = unsafeBitCast(scaleSymbol, to: GetScale.self)
        }
        guard let propertySymbol = dlsym(library, "SLSSetConnectionProperty") else { return }
        let setProperty = unsafeBitCast(propertySymbol, to: SetProperty.self)
        canHide = setProperty(connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
    }

    isolated deinit {
        if let skyLight { dlclose(skyLight) }
    }

    var cursorScale: Double? {
        var value: Float = 1
        guard let getScale, getScale(connection, &value) == 0, value.isFinite, value >= 1 else { return nil }
        return Double(value)
    }

    var isHiddenByUs: Bool { ownership.isHiddenByUs }

    func update(wantsHidden: Bool, time: TimeInterval) {
        guard let action = ownership.action(wantsHidden: wantsHidden && canHide, time: time) else { return }
        let display = CGMainDisplayID()
        let result = action == .hide ? CGDisplayHideCursor(display) : CGDisplayShowCursor(display)
        if result == .success {
            ownership.complete(action, time: time)
        } else {
            if action == .hide { canHide = false }
            log.error("Cursor visibility change failed: \(result.rawValue)")
        }
    }

    @discardableResult
    func restore() -> Bool {
        update(wantsHidden: false, time: CACurrentMediaTime())
        return !isHiddenByUs
    }
}

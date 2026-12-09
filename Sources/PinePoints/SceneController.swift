import AppKit
import CoreGraphics
import QuartzCore
import PineCore

private struct CursorTransition {
    enum Mode { case tree, text, other }
    private static let duration = 0.24
    private var mode = Mode.other
    private var start = -Double.infinity
    private var from = 0.0

    mutating func update(to next: Mode, at now: Double, animated: Bool) -> Double {
        if next != mode {
            from = amount(at: now)
            start = animated && next != .other && mode != .other ? now : -.infinity
            mode = next
        }
        if !animated { start = -.infinity }
        return amount(at: now)
    }

    func isRunning(at now: Double) -> Bool { now - start < Self.duration }

    private func amount(at now: Double) -> Double {
        let target = mode == .text ? 1.0 : 0.0
        let progress = min(1, (now - start) / Self.duration)
        return from + (target - from) * progress
    }

    static func alpha(_ phase: Double) -> Double { phase * phase * (3 - 2 * phase) }

    static func rebound(_ phase: Double) -> Double {
        let tail = phase - 1
        return 1 + tail * tail * (2.70158 * tail + 1.70158)
    }
}

@MainActor
final class SceneController {
    let preferences = Preferences()
    let art = TreeArtRenderer()
    var popoverFrame: () -> CGRect? = { nil }

    private var renderer: MetalRenderer?
    private let packStore = SpritePackStore()
    private var builtInPreviewStyle: VisualStyle?
    private let visibility = CursorVisibilityController()
    private let classifier = SystemCursorClassifier()
    private let accessDefaults = UserDefaults(suiteName: "com.apple.universalaccess")
    private var overlays: [CGDirectDisplayID: DisplayOverlay] = [:]
    private var frameTimer: Timer?
    private var pollTimer: Timer?
    private var monitors: [Any] = []
    private var observations: [(NotificationCenter, NSObjectProtocol)] = []
    private var stopped = false

    private var cursor = CursorKind.other
    private var cursorStability = CursorStability()
    private var quiet: QuietReasons = []
    private var trackingMenu = false
    private var overDemoField = false
    private var overPanel = false
    private var pressed = false
    private var dragged = false
    private var night = false
    private var cursorScale = 1.0
    private var primaryTop: CGFloat?

    private var motion = PointerMotion()
    private var tree = TreeMotion()
    private var field = ParticleField(seed: UInt64.random(in: .min ... .max))
    private var chargeLights = ChargeLights()
    private var chargeWindow: CGWindowID?
    private var textEffect = TextInputEffect()
    private var shake = ShakeLocate()
    private var transition = CursorTransition()
    private var lastTextPose: TextPose?
    private var companion = Vector.zero
    private var companionVelocity = Vector.zero
    private var companionSet = false
    private var treePosition = Vector.zero
    private var treeOpacity = 0.0
    private var hover = 0.0
    private var lastPointer = Vector.zero
    private var lastPointerTime = 0.0
    private var lightEpoch = 0.0
    private var lightTime = 0.0
    private var lastLocateTime = -Double.infinity
    private var wasVortex = false
    private var lastVortexSeed = -Double.infinity

    private var lastFrame = 0.0
    private var lastMelt = 0.0
    private var lastMist = -Double.infinity
    private var nextEnvironment = 0.0

    private var usable: Bool { preferences.enabled && renderer != nil }
    private var policy: ScenePolicy {
        ScenePolicy(enabled: usable, menuOpen: trackingMenu || (overPanel && !overDemoField),
                    cursor: cursor, quiet: !quiet.isEmpty, replacesTextCursor: preferences.textInputStyle != .none)
    }
    private var allowsCharge: Bool { policy.animates && !overPanel }

    init() {
        reloadSpritePacks()
    }

    func start() {
        let time = CACurrentMediaTime()
        treePosition = mousePosition
        lastPointer = treePosition
        lastPointerTime = time
        lightEpoch = time
        motion.reset(at: treePosition)
        lastFrame = time - 1.0 / 60
        lastMelt = time
        reloadSpritePacks()
        renderer = MetalRenderer(art: art)
        observeEnvironment()
        installMouseMonitors()
        poll(time, redraw: true)
        pollTimer = timer(interval: 1.0 / 12, tolerance: 0.012) { [weak self] in
            self?.poll(CACurrentMediaTime())
        }
    }

    func preferencesChanged() {
        guard !stopped else { return }
        if builtInPreviewStyle != preferences.visualStyle, !preferences.availablePacks.isEmpty {
            preferences.availablePacks[0] = packStore.builtInPack(visualStyle: preferences.visualStyle)
            builtInPreviewStyle = preferences.visualStyle
        }
        applySelectedPack()
        if !preferences.snow || !preferences.enabled { overlays.values.forEach { $0.clearSnow() } }
        if !preferences.trail { field.resetTrail() }
        if preferences.textInputStyle == .none { lastTextPose = nil }
        if !preferences.enabled {
            cursorStability.reset()
            chargeLights.cancel()
            field = ParticleField(seed: UInt64.random(in: .min ... .max))
            tree = TreeMotion()
            textEffect = TextInputEffect()
            transition = CursorTransition()
            lastTextPose = nil
            companionSet = false
            shake.cancel()
            wasVortex = false
            treeOpacity = 0
            hover = 0
            pressed = false
            dragged = false
        }
        night = preferences.isNight
        configureShake()
        poll(CACurrentMediaTime(), redraw: true)
    }

    func selectSpritePack(_ id: String) {
        preferences.selectedPackID = id
        if let manifest = preferences.availablePacks.first(where: { $0.id == id })?.manifest {
            preferences.visualStyle = manifest.style
        }
        preferencesChanged()
    }

    func reloadSpritePacks() {
        preferences.availablePacks = packStore.loadPacks(visualStyle: preferences.visualStyle)
        builtInPreviewStyle = preferences.visualStyle
        if !preferences.availablePacks.contains(where: { $0.id == preferences.selectedPackID }) {
            preferences.selectedPackID = SpritePackManifest.builtInTreeID
        }
        applySelectedPack()
        if pollTimer != nil { poll(CACurrentMediaTime(), redraw: true) }
    }

    func openLocalSpritePacksFolder() {
        packStore.openLocalDirectory()
    }

    private func applySelectedPack() {
        let activePack = preferences.availablePacks.first { $0.id == preferences.selectedPackID }
            ?? preferences.availablePacks.first { $0.id == SpritePackManifest.builtInTreeID }
        if art.setActivePack(activePack) { renderer?.refreshAtlas(art: art) }
    }

    func menuTracking(_ open: Bool) {
        trackingMenu = open
        if open {
            cursorStability.reset()
            visibility.restore()
        }
        poll(CACurrentMediaTime(), redraw: true)
    }

    func popoverChanged(isOpen: Bool) {
        if isOpen { chargeLights.cancel() }
        else { overDemoField = false }
        poll(CACurrentMediaTime(), redraw: true)
    }

    func demoTextTracking(_ inside: Bool) {
        overDemoField = inside
        poll(CACurrentMediaTime(), redraw: true)
    }

    func triggerPreview(at position: Vector? = nil) {
        guard usable, preferences.shakeLocateStyle != .off else { return }
        let mouse = mousePosition
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: mouse.x, y: mouse.y)) }
            ?? NSScreen.screens.first
        let center = position ?? screen.map { Vector(x: $0.visibleFrame.midX, y: $0.visibleFrame.midY) } ?? mouse
        let now = CACurrentMediaTime()
        configureShake()
        shake.triggerPreview(at: center, time: now)
        advance(now)
    }

    @discardableResult
    func stop() -> Bool {
        if !stopped {
            stopped = true
            cursorStability.reset()
            chargeLights.cancel()
            frameTimer?.invalidate()
            pollTimer?.invalidate()
            frameTimer = nil
            pollTimer = nil
            for monitor in monitors { NSEvent.removeMonitor(monitor) }
            monitors.removeAll()
            for (center, token) in observations { center.removeObserver(token) }
            observations.removeAll()
            for overlay in overlays.values { overlay.window.close() }
            overlays.removeAll()
        }
        return visibility.restore()
    }

    private var mousePosition: Vector {
        let position = NSEvent.mouseLocation
        return Vector(x: position.x, y: position.y)
    }

    private func installMouseMonitors() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .scrollWheel]
        if let remote = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }) {
            monitors.append(remote)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }) {
            monitors.append(local)
        }
    }

    private func handle(_ event: NSEvent) {
        guard !stopped, usable else { return }
        let now = CACurrentMediaTime()
        let position = screenPosition(of: event)
        let panel = isOverPanel(position)
        switch event.type {
        case .leftMouseDown:
            pressed = true
            dragged = false
            if !panel, !trackingMenu, policy.animates { field.pulse(at: position) }
            chargeLights.cancel()
            let wasHoldingOther = cursorStability.isHoldingOther
            let isChargeClick = event.clickCount == 1 && !panel && !trackingMenu
            if isChargeClick || wasHoldingOther {
                _ = readCursor(at: position, time: now)
                if wasHoldingOther && !policy.wantsHiddenCursor { visibility.restore() }
            }
            if isChargeClick, allowsCharge, shake.snapshot(at: now) == nil {
                chargeWindow = frontmostWindow()
                chargeLights.begin(at: position, time: min(now, event.timestamp))
            }
        case .leftMouseDragged:
            dragged = true
            chargeLights.move(to: position, time: now)
            if chargeLights.isPendingOrCharging { _ = readCursor(at: position, time: now) }
            textEffect.setDragging(true, at: now)
            if !trackingMenu { noteInputMovement(position, eventTime: event.timestamp, now: now, panel: panel) }
        case .leftMouseUp:
            if chargeLights.isPendingOrCharging {
                _ = readCursor(at: position, time: now)
                chargeLights.move(to: position, time: now)
                if let charge = chargeLights.release(at: min(now, event.timestamp)),
                   allowsCharge, shake.snapshot(at: now) == nil,
                   frontmostWindow() == chargeWindow, !FullScreenDetector.hasFrontmostFullScreenWindow() {
                    field.pulse(at: position, strength: 1 + 1.3 * charge)
                    field.emitChargeBurst(at: position, charge: charge)
                }
            }
            if pressed, !dragged { textEffect.clicked(at: now) }
            pressed = false
            dragged = false
            textEffect.setDragging(false, at: now)
        case .scrollWheel:
            if !panel, !trackingMenu, policy.animates, event.scrollingDeltaY > 0 { field.lift() }
        case .mouseMoved:
            if !trackingMenu { noteInputMovement(position, eventTime: event.timestamp, now: now, panel: panel) }
        default:
            return
        }
        wakeFrames(at: now)
    }

    private func noteInputMovement(_ point: Vector, eventTime: Double, now: Double, panel: Bool) {
        // Event timestamps share the monotonic clock with Core Animation. Keep delayed events bounded.
        let time = min(now, max(now - 0.15, eventTime))
        if !panel || overDemoField { shake.sample(point, at: time) }
        if point != lastPointer {
            let elapsed = time - lastPointerTime
            let speed = elapsed > 0 && elapsed < 0.16 ? (point - lastPointer).length / elapsed : 0
            textEffect.moved(at: now, speed: speed)
            lastPointer = point
            lastPointerTime = time
        }
    }

    private func screenPosition(of event: NSEvent) -> Vector {
        if let window = event.window {
            let point = window.convertPoint(toScreen: event.locationInWindow)
            return Vector(x: point.x, y: point.y)
        }
        if let primaryTop, let point = event.cgEvent?.location {
            return Vector(x: point.x, y: primaryTop - point.y)
        }
        return mousePosition
    }

    private func isOverPanel(_ point: Vector) -> Bool {
        popoverFrame()?.contains(CGPoint(x: point.x, y: point.y)) == true
    }

    private func frontmostWindow() -> CGWindowID? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return nil }
        // WindowServer lists windows front to back. Only normal window IDs are needed.
        return windows.first {
            ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
        }?[kCGWindowNumber as String] as? CGWindowID
    }

    private func observeEnvironment() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                     NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            observe(workspace, name: name)
        }
        for name in [NSApplication.didChangeScreenParametersNotification, .NSProcessInfoPowerStateDidChange,
                     NSColor.systemColorsDidChangeNotification] {
            observe(.default, name: name)
        }
        observe(DistributedNotificationCenter.default(), name: .init("AppleInterfaceThemeChangedNotification"))
    }

    private func observe(_ center: NotificationCenter, name: Notification.Name) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let applicationOrSpaceChanged = name == NSWorkspace.didActivateApplicationNotification
                    || name == NSWorkspace.activeSpaceDidChangeNotification
                if applicationOrSpaceChanged {
                    self.cursorStability.reset()
                    self.chargeLights.cancel()
                }
                if applicationOrSpaceChanged || name == NSWorkspace.didWakeNotification
                    || name == NSWorkspace.sessionDidBecomeActiveNotification {
                    self.visibility.reassertBackgroundPermission()
                }
                self.nextEnvironment = 0
                self.poll(CACurrentMediaTime(), redraw: true)
            }
        }
        observations.append((center, token))
    }

    private func updateEnvironment() -> Bool {
        var reasons: QuietReasons = []
        if ProcessInfo.processInfo.isLowPowerModeEnabled { reasons.insert(.lowPower) }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { reasons.insert(.reducedMotion) }
        if FullScreenDetector.hasFrontmostFullScreenWindow() { reasons.insert(.fullScreen) }

        let appearance = preferences.isNight
        let screensChanged = refreshDisplays()
        let accentChanged = art.refreshAccent()
        if accentChanged { renderer?.refreshAtlas(art: art) }
        let scale = visibility.cursorScale ?? max(1, accessDefaults?.double(forKey: "mouseDriverCursorSize") ?? 1)
        let changed = quiet != reasons || night != appearance || screensChanged || accentChanged || scale != cursorScale
        cursorScale = scale
        quiet = reasons
        night = appearance
        configureShake()
        return changed
    }

    private func configureShake() {
        let allowed = !(accessDefaults?.bool(forKey: "CGDisableCursorLocationMagnification") ?? false)
            && !quiet.contains(.fullScreen) && !quiet.contains(.lowPower)
        shake.configure(style: preferences.shakeLocateStyle, naturalEnabled: allowed,
                        reducedMotion: quiet.contains(.reducedMotion))
    }

    private func refreshDisplays() -> Bool {
        guard let renderer else { return false }
        let screens = NSScreen.screens
        primaryTop = screens.first?.frame.maxY
        var next: [CGDirectDisplayID: DisplayOverlay] = [:]
        var changed = false
        for screen in screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { continue }
            let id = number.uint32Value
            let previous = overlays.removeValue(forKey: id)
            if let overlay = previous, overlay.frame == screen.frame, overlay.backingScale == screen.backingScaleFactor {
                let oldGround = overlay.ground
                overlay.updateGround(for: screen)
                next[id] = overlay
                if oldGround != overlay.ground { changed = true }
            } else {
                next[id] = DisplayOverlay(screen: screen, renderer: renderer)
                previous?.window.close()
                changed = true
            }
        }
        if !overlays.isEmpty { changed = true }
        overlays.values.forEach { $0.window.close() }
        overlays = next
        return changed
    }

    private func readCursor(at position: Vector, time now: Double) -> Bool {
        let panel = isOverPanel(position)
        let raw: CursorKind
        if !usable || trackingMenu {
            raw = .other
        } else if panel, overDemoField {
            // SwiftUI's native text field owns the I-beam. Use its hover state before WindowServer catches up.
            raw = .textInput(vertical: false)
        } else {
            raw = classifier.classify()
        }
        let holdingAllowed = usable && !trackingMenu && !panel && !pressed && visibility.isHiddenByUs
        let next = cursorStability.resolve(raw, holdingAllowed: holdingAllowed, time: now)
        let changed = cursor != next || overPanel != panel
        cursor = next
        overPanel = panel
        if !allowsCharge { chargeLights.cancel() }
        let wantsReplaceTextCursor = policy.showsTextCursor && preferences.hidesCursor && visibility.canHide
        if (cursor.textOrientation != nil && !wantsReplaceTextCursor) || (panel && !overDemoField) || trackingMenu {
            visibility.restore()
        }
        return changed
    }

    private func poll(_ now: TimeInterval, redraw: Bool = false) {
        guard !stopped else { return }
        var changed = redraw
        if now >= nextEnvironment {
            if updateEnvironment() { changed = true }
            nextEnvironment = now + 1.0
        }
        let position = mousePosition
        if readCursor(at: position, time: now) { changed = true }
        if chargeLights.isPendingOrCharging, frontmostWindow() != chargeWindow {
            chargeLights.cancel()
            changed = true
        }
        let locator = shake.snapshot(at: now)
        let textDisplay = replacementDisplay(at: position, locating: locator)
        let needsTextHandoff = policy.showsTextCursor && ((textDisplay != nil) != visibility.isHiddenByUs)
        if changed || (frameTimer == nil && (position != motion.position || hasSnow || needsTextHandoff || cursorStability.isHoldingOther)) {
            advance(now)
        } else if frameTimer == nil {
            updateCursor(now, position: position, locating: locator, textDisplay: textDisplay)
            publishStatus()
        }
    }

    private var hasSnow: Bool {
        usable && preferences.snow && overlays.values.contains { !$0.snow.isEmpty }
    }

    private func wakeFrames(at now: TimeInterval) {
        guard frameTimer == nil else { return }
        lastFrame = now - 1.0 / 60
        frameTimer = timer(interval: 1.0 / 60, tolerance: 0.002) { [weak self] in
            self?.advance(CACurrentMediaTime())
        }
    }

    private func timer(interval: TimeInterval, tolerance: TimeInterval,
                       call: @escaping @MainActor @Sendable () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { call() }
        }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func advance(_ now: TimeInterval) {
        guard !stopped else { return }
        let dt = min(max(now - lastFrame, 0.001), 1.0 / 15)
        lastFrame = now
        let position = mousePosition
        _ = readCursor(at: position, time: now)
        if (position - lastPointer).length > 0.75, now - lastPointerTime > 0.05 {
            textEffect.moved(at: now)
            lastPointer = position
            lastPointerTime = now
        }

        let state = policy
        textEffect.observe(state.showsTextCursor ? cursor : .other, at: now)
        let activeText = textEffect.snapshot(at: now)
        let inText = cursor.textOrientation != nil
        let locating = usable ? shake.snapshot(at: now) : nil
        if !allowsCharge || locating != nil { chargeLights.cancel() }
        chargeLights.move(to: position, time: now)
        let charging = chargeLights.snapshot(at: now)
        let charge = charging?.charge ?? 0
        let locatingInText = inText && locating?.isPreview == false
        let textDisplay = replacementDisplay(at: position, locating: locating)
        let mode: CursorTransition.Mode = activeText != nil ? .text : (state.showsTree ? .tree : .other)
        let textAmount = transition.update(to: mode, at: now, animated: quiet.isEmpty && locating == nil)
        let textWeight = CursorTransition.alpha(textAmount)
        let replacingBeam = textDisplay != nil
        let canReplaceCursor = preferences.hidesCursor && visibility.canHide
        let treeWeight = state.showsTree && canReplaceCursor ? 1 : 1 - textWeight
        if activeText == nil {
            if mode != .tree || textAmount == 0 { lastTextPose = nil }
            companionSet = false
        }
        if locating != nil { lastLocateTime = now }
        let lightDeadline = max(lastPointerTime, lastLocateTime) + 2
        if quiet.isEmpty { lightTime = min(now, lightDeadline) - lightEpoch }
        let hoverAge = min(0.65, max(0, now - lastPointerTime))
        let hovering = state.animates && cursor == .pointingHand && locating == nil
        let treePressed = state.animates && pressed
        let start = motion.position
        let brake = state.animates ? motion.sample(position, dt: dt) : nil
        if !state.animates {
            motion.reset(at: position)
            field.resetTrail()
        }
        let animateTree = state.animates && locating == nil
        tree.update(dt: dt, velocityX: motion.velocity.x, accelerationX: motion.acceleration.x,
                    hovering: hovering, pressed: treePressed, animated: animateTree, charge: charge)
        hover = approach(hover, target: hovering ? 1 : 0, dt: dt, rate: 12)
        let blending = transition.isRunning(at: now)
        let treeTarget = state.showsTree || (blending && activeText != nil)
        if treeTarget && (canReplaceCursor || blending || visibility.isHiddenByUs) { treeOpacity = 1 }
        else if inText || overPanel || trackingMenu { treeOpacity = 0 }
        else { treeOpacity = approach(treeOpacity, target: treeTarget ? 1 : 0, dt: dt, rate: 25) }
        if treeTarget { treePosition = position }

        let scale = preferences.size.scale
        if state.animates && preferences.trail {
            field.emitTrail(from: start, to: position, velocity: motion.velocity, dt: dt)
            if let brake, !shake.suppressesBrake(at: now) {
                field.emitBrake(at: position, angle: tree.angle, scale: scale, squash: tree.squash, inherited: brake)
            }
        }
        let snowEnabled = usable && preferences.snow
        let displays = Array(overlays.values)
        let vortex = updateVortex(locating, inText: locatingInText, now: now)
        advanceParticles(dt: dt, now: now, snow: snowEnabled, from: start, to: position,
                         sweep: state.animates, displays: displays, vortex: vortex)

        var scene = Scene(isNight: night, isPixel: preferences.visualStyle == .pixel, time: lightTime)
        scene.customPointer = art.activePack?.manifest.map { CustomPointerSpec(pointer: $0.pointer) }
        var nativeBeamExclusion: CGRect?
        if !state.wantsHiddenCursor || (state.showsTextCursor && textDisplay == nil) { visibility.restore() }
        if usable {
            scene.locate = locatingInText ? nil : locating
            scene.particles = field.particles
            scene.pulses = field.pulses
            if let locating, !locatingInText {
                scene.tree = TreePose(position: locating.center, angle: tree.angle, squash: tree.squash,
                                      scale: scale * locating.scale, opacity: 1, hover: locating.intensity * 0.35)
            } else if treeOpacity > 0, treeWeight > 0, !replacingBeam, !inText || blending {
                let rebound = CursorTransition.rebound(1 - textAmount)
                let angle = tree.angle + .pi / 60 * (1 - rebound) + sin(hoverAge * 7) * 0.035 * hover
                scene.tree = TreePose(position: treePosition, angle: angle, squash: tree.squash,
                                      scale: scale * (0.90 + 0.10 * rebound), opacity: treeOpacity * treeWeight,
                                      hover: hover, charge: charge, litCount: charging?.litCount ?? 0,
                                      starReady: charging?.starReady ?? false, chargeAge: charging?.chargeAge ?? 0)
            }
            if let orientation = cursor.textOrientation {
                let geometry = classifier.beamGeometry(vertical: orientation, scale: cursorScale)
                let center = position + geometry.offset
                let clearance = geometry.clearance
                nativeBeamExclusion = CGRect(x: center.x - clearance.halfWidth, y: center.y - clearance.halfHeight,
                                              width: clearance.halfWidth * 2, height: clearance.halfHeight * 2)
                if !replacingBeam { scene.beamExclusion = nativeBeamExclusion }
                if let activeText, locating == nil {
                    let textPose = makeTextPose(activeText, center: position, clearance: clearance,
                                                drawsBeam: replacingBeam, dt: dt)
                    lastTextPose = textPose
                    scene.text = transitionPose(textPose, phase: textAmount, opacity: replacingBeam ? 1 : textWeight)
                }
            } else if var outgoing = lastTextPose, textWeight > 0, locating == nil {
                outgoing.companion = position + (outgoing.companion - outgoing.cursor)
                outgoing.cursor = position
                outgoing.drawsBeam = false
                outgoing.allowsSparks = false
                scene.text = transitionPose(outgoing, phase: textAmount, opacity: textWeight)
            }
        }
        // Submit the replacement before hiding. If the drawable or OS hide is unavailable,
        // keep the native beam and give it the same clearance as ordinary native mode.
        displays.forEach { $0.present(scene, showSnow: snowEnabled) }
        updateCursor(now, position: position, locating: locating, textDisplay: textDisplay)
        if replacingBeam && !visibility.isHiddenByUs {
            scene.text?.drawsBeam = false
            scene.text?.opacity = textWeight
            lastTextPose?.drawsBeam = false
            scene.beamExclusion = nativeBeamExclusion
            displays.forEach { $0.present(scene, showSnow: snowEnabled) }
        }
        publishStatus()

        let textAnimating = locating == nil && activeText?.animating == true
        let lightAnimating = night && quiet.isEmpty && now < lightDeadline
            && (scene.tree != nil || scene.text?.style == .miniCompanion)
        let settled = tree.isSettled(hovering: hovering && animateTree, pressed: treePressed && animateTree,
                                     charge: charge)
        let busy = chargeLights.isPendingOrCharging || !field.particles.isEmpty || !field.pulses.isEmpty || !settled
            || treeOpacity != (treeTarget ? 1 : 0) || hover != (hovering ? 1 : 0)
            || (state.animates && (motion.velocity.length > 12 || (hovering && hoverAge < 0.65)))
            || textAnimating || lightAnimating || blending || locating != nil
            || cursorStability.isHoldingOther || displays.contains(where: \.needsFrame)
        if busy {
            wakeFrames(at: now)
        } else {
            frameTimer?.invalidate()
            frameTimer = nil
        }
    }

    private func makeTextPose(_ state: TextInputEffect.Snapshot, center: Vector, clearance: BeamClearance,
                              drawsBeam: Bool, dt: Double) -> TextPose {
        let target = center + Vector(x: 16, y: -8) * cursorScale
        if !companionSet || (companion - target).length > 65 {
            companion = target
            companionVelocity = .zero
            companionSet = true
        }
        let steps = max(1, Int(ceil(dt * 120)))
        let step = dt / Double(steps)
        for _ in 0..<steps {
            let acceleration = (target - companion) * 310 - companionVelocity * 27
            companionVelocity = companionVelocity + acceleration * step
            companion = companion + companionVelocity * step
        }
        let delta = center - (lastTextPose?.cursor ?? center)
        let lean = min(0.59, max(-0.59, -delta.x / max(1, dt * 1_120)))
        return TextPose(cursor: center, clearance: clearance, scale: cursorScale, style: preferences.textInputStyle,
                        effect: state, lean: lean, companion: companion, drawsBeam: drawsBeam,
                        allowsSparks: !dragged && quiet.isEmpty)
    }

    private func transitionPose(_ source: TextPose, phase: Double, opacity: Double) -> TextPose {
        var text = source
        let rebound = CursorTransition.rebound(phase)
        text.scale *= 0.90 + 0.10 * rebound
        text.angle = -.pi / 60 * (1 - rebound)
        text.opacity = opacity
        return text
    }

    private func updateVortex(_ locate: ShakeLocate.Snapshot?, inText: Bool, now: Double) -> Vector? {
        guard let locate, locate.style == .snowVortex, !locate.reducedMotion, !inText else {
            wasVortex = false
            return nil
        }
        if locate.releaseAge == nil {
            if !wasVortex || now - lastVortexSeed >= 0.18 {
                field.seedVortex(around: locate.center)
                lastVortexSeed = now
            }
            wasVortex = true
            return locate.center
        }
        if wasVortex { field.disperseVortex(at: locate.center) }
        wasVortex = false
        return nil
    }

    private func advanceParticles(dt: Double, now: Double, snow: Bool, from start: Vector, to position: Vector,
                                  sweep: Bool, displays: [DisplayOverlay], vortex: Vector?) {
        if snow && sweep && (position - start).length > 1.25, now - lastMist >= 0.065 {
            for display in displays {
                if let swept = display.sweep(from: start, to: position), swept.amount > 0.16 {
                    field.emitMist(at: swept.position, amount: swept.amount)
                    lastMist = now
                    break
                }
            }
        }
        field.advance(dt: dt, vortex: vortex) { start, particle in
            guard snow else { return false }
            var hit: (DisplayOverlay, Vector)?
            for display in displays {
                if let point = display.ground.crossing(from: start, to: particle.position),
                   point.y > (hit?.1.y ?? -.infinity) {
                    hit = (display, point)
                }
            }
            guard let (display, point) = hit else { return false }
            display.deposit(at: point.x, amount: (0.13 + 0.44 * particle.style.snow) * particle.scale)
            return true
        }
        if now - lastMelt >= 1.0 / 12 {
            if snow { displays.forEach { $0.melt(dt: now - lastMelt) } }
            lastMelt = now
        }
    }

    private func replacementDisplay(at position: Vector, locating: ShakeLocate.Snapshot?) -> DisplayOverlay? {
        guard policy.showsTextCursor, locating == nil, preferences.hidesCursor, visibility.canHide else { return nil }
        return display(at: position)
    }

    private func display(at position: Vector) -> DisplayOverlay? {
        let point = CGPoint(x: position.x, y: position.y)
        return overlays.values.first { $0.frame.contains(point) && $0.window.isVisible }
    }

    private func updateCursor(_ now: TimeInterval, position: Vector, locating: ShakeLocate.Snapshot?,
                              textDisplay: DisplayOverlay?) {
        let state = policy
        if state.showsTextCursor {
            let beamReady = textDisplay?.submittedTextBeam != nil
            let continuing = visibility.isHiddenByUs && textDisplay?.submittedTree != nil
            visibility.update(wantsHidden: (beamReady || continuing) && locating == nil, time: now)
            return
        }
        let activeDisplay = display(at: position)
        let treeReady = activeDisplay?.submittedTree != nil
        let continuing = visibility.isHiddenByUs && activeDisplay?.submittedTextBeam != nil
        visibility.update(wantsHidden: state.showsTree && preferences.hidesCursor
                          && (treeReady || continuing) && locating?.isPreview != true, time: now)
    }

    private func publishStatus() {
        let status: String
        if !preferences.enabled { status = "已暂停" }
        else if renderer == nil { status = "静默 · Metal 不可用" }
        else if !quiet.isEmpty { status = "静默 · " + quiet.description }
        else if cursor.textOrientation != nil { status = "运行中 · 文字输入" }
        else if cursor == .other { status = "静默 · 跟随系统指针" }
        else if preferences.hidesCursor && !visibility.canHide { status = "运行中 · 保留系统指针" }
        else { status = "运行中" }
        if preferences.status != status { preferences.status = status }
    }

    private func approach(_ value: Double, target: Double, dt: Double, rate: Double) -> Double {
        let next = target + (value - target) * exp(-dt * rate)
        return abs(next - target) < 0.007 ? target : next
    }
}

import AppKit
import CoreGraphics
import QuartzCore
import PineCore

@MainActor
final class SceneController {
    let preferences = Preferences()
    let art = TreeArtRenderer()

    private let visibility = CursorVisibilityController()
    private let classifier = SystemCursorClassifier()
    private var overlays: [CGDirectDisplayID: DisplayOverlay] = [:]
    private var frameTimer: Timer?
    private var pollTimer: Timer?
    private var monitors: [Any] = []
    private var observations: [(NotificationCenter, NSObjectProtocol)] = []
    private var stopped = false

    private var cursor = CursorKind.other
    private var quiet: QuietReasons = []
    private var menuOpen = false
    private var pressed = false
    private var night = false

    private var motion = PointerMotion()
    private var tree = TreeMotion()
    private var field = ParticleField(seed: UInt64.random(in: .min ... .max))
    private var treePosition = Vector.zero
    private var treeOpacity = 0.0
    private var hover = 0.0

    private var lastFrame = 0.0
    private var lastMelt = 0.0
    private var lastMist = -Double.infinity
    private var nextEnvironment = 0.0

    private var policy: ScenePolicy {
        ScenePolicy(enabled: preferences.enabled, menuOpen: menuOpen, cursor: cursor, quiet: !quiet.isEmpty)
    }

    var status: String {
        if !preferences.enabled { return "已暂停" }
        if !quiet.isEmpty { return "静默 · " + quiet.description }
        if cursor == .textInput { return "静默 · 文字输入" }
        if cursor == .other { return "静默 · 跟随系统指针" }
        if preferences.hidesCursor && !visibility.canHide { return "运行中 · 保留系统箭头" }
        return "运行中"
    }

    func start() {
        let time = CACurrentMediaTime()
        treePosition = mousePosition
        motion.reset(at: treePosition)
        lastFrame = time - 1.0 / 60
        lastMelt = time
        observeEnvironment()
        installMouseMonitors()
        poll(time)
        pollTimer = timer(interval: 1.0 / 12, tolerance: 0.005) { [weak self] in
            self?.poll(CACurrentMediaTime())
        }
    }

    func preferencesChanged() {
        guard !stopped else { return }
        if !preferences.snow || !preferences.enabled { overlays.values.forEach { $0.clearSnow() } }
        if !preferences.trail { field.resetTrail() }
        if !preferences.enabled {
            field = ParticleField(seed: UInt64.random(in: .min ... .max))
            tree = TreeMotion()
            treeOpacity = 0
            hover = 0
            pressed = false
        }
        night = preferences.isNight
        poll(CACurrentMediaTime(), redraw: true)
    }

    func menuTracking(_ open: Bool) {
        menuOpen = open
        pressed = false
        if open {
            visibility.restore()
            treeOpacity = 0
            field.resetTrail()
        }
        poll(CACurrentMediaTime(), redraw: true)
    }

    @discardableResult
    func stop() -> Bool {
        if !stopped {
            stopped = true
            frameTimer?.invalidate()
            pollTimer?.invalidate()
            frameTimer = nil
            pollTimer = nil
            for monitor in monitors { NSEvent.removeMonitor(monitor) }
            monitors.removeAll()
            for (center, token) in observations { center.removeObserver(token) }
            observations.removeAll()
        }
        let restored = visibility.restore()
        if restored {
            overlays.values.forEach { $0.window.close() }
            overlays.removeAll()
        }
        return restored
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
        guard !stopped, preferences.enabled, !menuOpen else { return }
        let animates = policy.animates
        switch event.type {
        case .leftMouseDown:
            guard animates else { return }
            pressed = true
            field.pulse(at: screenPosition(of: event))
        case .leftMouseUp:
            pressed = false
        case .scrollWheel:
            if animates, event.scrollingDeltaY > 0 { field.lift() }
        default:
            break
        }
        if policy.showsTree { wakeFrames(at: CACurrentMediaTime()) }
    }

    private func screenPosition(of event: NSEvent) -> Vector {
        if let window = event.window {
            let point = window.convertPoint(toScreen: event.locationInWindow)
            return Vector(x: point.x, y: point.y)
        }
        if let point = event.cgEvent?.location, let primary = NSScreen.screens.first {
            return Vector(x: point.x, y: primary.frame.maxY - point.y)
        }
        return mousePosition
    }

    private func observeEnvironment() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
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
        let changed = quiet != reasons || night != appearance || screensChanged || accentChanged
        quiet = reasons
        night = appearance
        return changed
    }

    private func refreshDisplays() -> Bool {
        var next: [CGDirectDisplayID: DisplayOverlay] = [:]
        var changed = false
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { continue }
            let id = number.uint32Value
            let previous = overlays.removeValue(forKey: id)
            if let overlay = previous,
               overlay.frame == screen.frame, overlay.backingScale == screen.backingScaleFactor {
                let oldGround = overlay.ground
                overlay.updateGround(for: screen)
                next[id] = overlay
                if oldGround != overlay.ground { changed = true }
            } else {
                next[id] = DisplayOverlay(screen: screen, art: art)
                previous?.window.close()
                changed = true
            }
        }
        if !overlays.isEmpty { changed = true }
        overlays.values.forEach { $0.window.close() }
        overlays = next
        return changed
    }

    private func poll(_ now: TimeInterval, redraw: Bool = false) {
        guard !stopped else { return }
        let nextCursor = preferences.enabled ? classifier.classify() : .other
        var changed = redraw || nextCursor != cursor
        cursor = nextCursor

        if now >= nextEnvironment {
            if updateEnvironment() { changed = true }
            nextEnvironment = now + 1
        }
        if !policy.showsTree {
            visibility.restore()
            if cursor == .textInput { treeOpacity = 0 }
        }
        if changed || (frameTimer == nil && (mousePosition != motion.position || hasSnow)) {
            advance(now)
        } else {
            updateCursor(now)
        }
    }

    private var hasSnow: Bool {
        preferences.enabled && preferences.snow && overlays.values.contains { !$0.snow.isEmpty }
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
        let start = motion.position
        let state = policy
        let hovering = state.animates && cursor == .pointingHand

        if !state.animates {
            pressed = false
            motion.reset(at: position)
            field.resetTrail()
        }
        let brake = state.animates ? motion.sample(position, dt: dt) : nil
        tree.update(dt: dt, velocityX: motion.velocity.x, accelerationX: motion.acceleration.x,
                    hovering: hovering, pressed: pressed, animated: state.animates)
        hover = approach(hover, target: hovering ? 1 : 0, dt: dt, rate: 12)
        treeOpacity = approach(treeOpacity, target: state.showsTree ? 1 : 0, dt: dt, rate: 25)
        if state.showsTree { treePosition = position }

        let scale = preferences.size.scale
        if state.animates && preferences.trail {
            field.emitTrail(from: start, to: position, velocity: motion.velocity, dt: dt)
            if let brake {
                field.emitBrake(at: position, angle: tree.angle, scale: scale, squash: tree.squash, inherited: brake)
            }
        }

        let snowEnabled = preferences.enabled && preferences.snow
        let displays = Array(overlays.values)
        if snowEnabled && state.animates && (position - start).length > 1.25 {
            for display in displays {
                if let swept = display.sweep(from: start, to: position), swept.amount > 0.16,
                   now - lastMist >= 0.065 {
                    field.emitMist(at: swept.position, amount: swept.amount)
                    lastMist = now
                }
            }
        }

        field.advance(dt: dt) { start, particle in
            guard snowEnabled else { return false }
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
            if snowEnabled { displays.forEach { $0.melt(dt: now - lastMelt) } }
            lastMelt = now
        }

        var scene = Scene(isNight: night)
        if preferences.enabled && !menuOpen {
            if treeOpacity > 0, cursor != .textInput {
                scene.tree = TreePose(position: treePosition, angle: tree.angle, squash: tree.squash,
                                      scale: scale, opacity: treeOpacity, hover: hover,
                                      starRotation: sin(now * 1.9) * 0.19 * hover)
            }
            scene.particles = field.particles
            scene.pulses = field.pulses
        }
        displays.forEach { $0.present(scene, showSnow: snowEnabled && !menuOpen) }
        updateCursor(now)

        let busy = !field.particles.isEmpty || !field.pulses.isEmpty || !tree.isAtRest
            || treeOpacity != (state.showsTree ? 1 : 0) || hover != (hovering ? 1 : 0)
            || (state.animates && (hovering || pressed || motion.velocity.length > 12))
        if busy {
            wakeFrames(at: now)
        } else {
            frameTimer?.invalidate()
            frameTimer = nil
        }
    }

    private func updateCursor(_ now: TimeInterval) {
        let tip = CGPoint(x: treePosition.x, y: treePosition.y)
        let starCenter = CGPoint(x: tip.x, y: tip.y - 4.6 * preferences.size.scale)
        // Keep the system arrow when the screen edge clips the star below its tip.
        let canSeeStar = overlays.values.contains { $0.frame.contains(tip) }
            && overlays.values.contains { $0.frame.contains(starCenter) }
        visibility.update(
            wantsHidden: policy.wantsHiddenCursor && preferences.hidesCursor && canSeeStar && treeOpacity >= 0.76,
            time: now
        )
    }

    private func approach(_ value: Double, target: Double, dt: Double, rate: Double) -> Double {
        let next = target + (value - target) * exp(-dt * rate)
        return abs(next - target) < 0.007 ? target : next
    }
}

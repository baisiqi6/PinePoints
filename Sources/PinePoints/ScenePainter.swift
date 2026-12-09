import AppKit
import PineCore

struct SceneDraws: Equatable {
    var backShapes: [MetalInstance] = []
    var sprites: [MetalInstance] = []
    var frontAdditiveShapes: [MetalInstance] = []
    var frontGlassShapes: [MetalInstance] = []

    var batches: [[MetalInstance]] { [backShapes, sprites, frontAdditiveShapes, frontGlassShapes] }

    var isEmpty: Bool {
        backShapes.isEmpty && sprites.isEmpty && frontAdditiveShapes.isEmpty && frontGlassShapes.isEmpty
    }

    mutating func reset() {
        backShapes.removeAll(keepingCapacity: true)
        sprites.removeAll(keepingCapacity: true)
        frontAdditiveShapes.removeAll(keepingCapacity: true)
        frontGlassShapes.removeAll(keepingCapacity: true)
    }
}

/// Builds the three layers in screen points. The shaders own coverage and blending.
@MainActor
struct ScenePainter {
    private enum Shape: UInt32 {
        case ring, line, globeBack, spotlight, screenEdge, bank, flame, cap, glow, beam, globeGlass
    }

    private enum Layer { case back, additive, glass }

    private static let jewels: [(Vector, SIMD3<Float>)] = [
        (Vector(x: 0.148, y: -0.266), SIMD3(1, 0.74, 0.24)),
        (Vector(x: 0.087, y: -0.443), SIMD3(1, 0.28, 0.36)),
        (Vector(x: 0.261, y: -0.424), SIMD3(0.45, 0.88, 1)),
        (Vector(x: 0.361, y: -0.544), SIMD3(1, 0.74, 0.24)),
        (Vector(x: 0.125, y: -0.604), SIMD3(0.45, 0.88, 1)),
        (Vector(x: 0.491, y: -0.704), SIMD3(1, 0.28, 0.36)),
        (Vector(x: 0.296, y: -0.750), SIMD3(0.45, 0.88, 1)),
        (Vector(x: 0.135, y: -0.805), SIMD3(1, 0.74, 0.24)),
    ]
    private static let jewelChargeOrder = jewels.indices.sorted { jewels[$0].0.y < jewels[$1].0.y }
    private static let pixelJewels: [(Vector, SIMD3<Float>)] = [
        (Vector(x: 0.1094, y: -0.2969), SIMD3(1, 0.74, 0.24)),
        (Vector(x: 0.0781, y: -0.4219), SIMD3(1, 0.28, 0.36)),
        (Vector(x: 0.2344, y: -0.4219), SIMD3(0.45, 0.88, 1)),
        (Vector(x: 0.2969, y: -0.5469), SIMD3(1, 0.74, 0.24)),
        (Vector(x: 0.1094, y: -0.5781), SIMD3(0.45, 0.88, 1)),
        (Vector(x: 0.4219, y: -0.7031), SIMD3(1, 0.28, 0.36)),
        (Vector(x: 0.2656, y: -0.7344), SIMD3(0.45, 0.88, 1)),
        (Vector(x: 0.1094, y: -0.7969), SIMD3(1, 0.74, 0.24)),
    ]
    private static let pixelJewelChargeOrder = pixelJewels.indices.sorted { pixelJewels[$0].0.y < pixelJewels[$1].0.y }

    let frame: CGRect
    let backingScale: CGFloat
    var draws = SceneDraws()
    private var tiles: [AtlasTile?] = []
    private var customPointer: CustomPointerSpec?
    private var origin: Vector { Vector(x: frame.minX, y: frame.minY) }
    private let gold = SIMD3<Float>(1, 0.77, 0.40)
    private let ice = SIMD3<Float>(0.89, 0.96, 1)

    init(frame: CGRect, backingScale: CGFloat) {
        self.frame = frame
        self.backingScale = backingScale
    }

    mutating func prepare(_ scene: Scene, tiles: [AtlasTile?], snow: SnowBank?, ground: GroundLine) {
        self.tiles = tiles
        customPointer = scene.customPointer
        draws.reset()
        let lit = scene.isNight || spotlightLights(scene)
        if let locate = scene.locate {
            locateEffects(locate, tree: scene.tree, lit: lit)
        }
        if let snow {
            let baseline = ground.height - frame.minY
            shape(.bank, at: Vector(x: frame.midX, y: ground.height + ground.maximumDepth / 2),
                  width: frame.width, height: ground.maximumDepth + 4 / backingScale, color: ice, alpha: 1,
                  data: SIMD4(Float(baseline), Float(snow.depths.count), Float(0.75 / backingScale), 0))
        }
        for particle in scene.particles { draw(particle) }
        for pulse in scene.pulses {
            ring(at: pulse.center, radius: pulse.radius, width: 0.82 * sqrt(pulse.strength),
                 alpha: pow(1 - pulse.progress, 1.6) * 0.85 * sqrt(pulse.strength))
        }
        if let tree = scene.tree { draw(tree, lit: lit, time: scene.time) }
        if let text = scene.text { draw(text, night: scene.isNight, lightTime: scene.time) }
    }

    private func spotlightLights(_ scene: Scene) -> Bool {
        guard let locate = scene.locate else { return false }
        return locate.style == .midnightSpotlight && !locate.reducedMotion
    }

    private mutating func draw(_ particle: Particle) {
        let p = particle
        let alpha = p.opacity
        if p.isChargeSpark {
            let angle = Double(p.variant) * 0.43 + p.age * p.spin * 6
            let size = 6 * p.scale
            glow(at: p.position, width: size, height: size * 0.32, angle: angle,
                 color: gold, alpha: alpha * 0.86, falloff: 1.6, layer: .additive)
            glow(at: p.position, width: size * 0.75, height: size * 0.32, angle: angle + .pi / 2,
                 color: gold, alpha: alpha * 0.65, falloff: 1.6, layer: .additive)
            return
        }
        if p.isMist {
            sprite(.mist, at: p.position, scale: p.scale * 0.95, squeeze: 0.72, alpha: alpha * 0.52)
            return
        }
        if p.style.comet > 0 {
            let speed = p.velocity.length
            if speed > 1 {
                let tail = p.velocity * (-min(18, speed * 0.035) / speed)
                line(from: p.position, to: p.position + tail, colors: gold, alpha: alpha * p.style.comet * 0.42,
                     width: 0.84 * p.scale, tipWidth: 0.20, fade: 1.35)
            }
            sprite(.comet, at: p.position, scale: p.radius / 3.15, alpha: alpha * p.style.comet)
        }
        let angle = p.age * p.spin + Double(p.variant) * 0.43
        flake(p.variant, at: p.position, scale: p.radius / 5.3, angle: angle, alpha: alpha * p.style.snow)
        sprite(.sparkle, at: p.position, scale: p.radius / 5.3,
               angle: angle + 4.4 * p.age * p.spin, alpha: alpha * p.style.star)
    }

    private mutating func draw(_ pose: TreePose, lit: Bool, time: Double, isCompanion: Bool = false) {
        var tree = pose
        if tree.starReady {
            tree.angle += 0.015 * sin(tree.chargeAge * 2 * .pi * 12)
        }
        let customID: AtlasSprite = lit ? .customNightTree : .customDayTree
        if let pack = customPointer, (!isCompanion || !pack.miniCompanionUsesDefaultTree),
           tiles[customID.rawValue] != nil {
            sprite(customID, at: tree.position, scale: tree.scale, squeeze: tree.squash,
                   angle: tree.angle, alpha: tree.opacity)
            if !pack.jewels.isEmpty { drawCustomJewels(tree, pack: pack, lit: lit, time: time) }
            drawAccent(tree, at: tree.point(pack.accentCenter), lit: lit)
            return
        }
        let id: AtlasSprite = lit ? .nightTree : .dayTree
        sprite(id, at: tree.position, scale: tree.scale, squeeze: tree.squash,
               angle: tree.angle, alpha: tree.opacity)
        if let art = tiles[id.rawValue]?.art, art != .procedural {
            let jewels = art == .pixel ? Self.pixelJewels : Self.jewels
            if tree.charge > 0 {
                let order = art == .pixel ? Self.pixelJewelChargeOrder : Self.jewelChargeOrder
                drawChargeJewels(tree, jewels: jewels, order: order)
            } else {
                for (index, (position, color)) in jewels.enumerated() {
                    let intensity = lit ? 0.7 + 0.3 * sin(1.3 * time + Double(index) * 2.399963) : 0.22
                    glow(at: tree.point(position * TreeArtRenderer.treeHeight), width: 6.0 * tree.scale,
                         height: 6.0 * tree.scale * tree.squash, angle: tree.angle,
                         color: color, alpha: 0.34 * intensity * tree.opacity, falloff: 1.65, layer: .additive)
                }
            }
        }
        drawAccent(tree, at: tree.point(starOffset(lit: lit)), lit: lit)
    }

    private mutating func drawAccent(_ tree: TreePose, at center: Vector, lit: Bool) {
        glow(at: center, width: 18 * tree.scale,
             height: 17 * tree.scale * tree.squash, angle: tree.angle,
             color: gold, alpha: tree.opacity * ((lit ? 0.22 : 0) + 0.24 * tree.hover),
             falloff: 2.0, layer: .additive)
        if tree.charge > 0 { drawChargeStar(tree, center: center) }
    }

    private mutating func drawCustomJewels(_ tree: TreePose, pack: CustomPointerSpec, lit: Bool, time: Double) {
        let count = pack.jewels.count
        let progress = tree.charge * Double(count)
        let litCount = min(count, Int(progress) + 1)
        let scale = tree.scale * pack.height / TreeArtRenderer.treeHeight
        for (index, jewel) in pack.jewels.enumerated() {
            let width: Double
            let alpha: Double
            if tree.charge > 0 {
                let isCharged = index < litCount
                let pulse = index == litCount - 1 ? 0.18 * sin(.pi * (progress - Double(index))) : 0
                width = (isCharged ? 9 * (1 + pulse) : 5) * scale
                alpha = isCharged ? 0.73 + pulse : 0.05
            } else {
                let intensity = lit ? 0.7 + 0.3 * sin(1.3 * time + Double(index) * 2.399963) : 0.22
                width = 6 * scale
                alpha = 0.34 * intensity
            }
            glow(at: tree.point(jewel.position), width: width, height: width * tree.squash,
                 angle: tree.angle, color: jewel.color, alpha: alpha * tree.opacity, falloff: 1.65, layer: .additive)
        }
    }

    private mutating func drawChargeJewels(_ tree: TreePose, jewels: [(Vector, SIMD3<Float>)], order: [Int]) {
        let step = tree.charge * 8 - Double(tree.litCount - 1)
        for (rank, index) in order.enumerated() {
            let (position, color) = jewels[index]
            let lit = rank < tree.litCount
            let pulse = rank == tree.litCount - 1 ? 0.18 * sin(.pi * step) : 0
            let width = (lit ? 9 * (1 + pulse) : 5) * tree.scale
            glow(at: tree.point(position * TreeArtRenderer.treeHeight), width: width,
                 height: width * tree.squash, angle: tree.angle, color: color,
                 alpha: (lit ? 0.73 + pulse : 0.05) * tree.opacity, falloff: 1.65, layer: .additive)
        }
    }

    private mutating func drawChargeStar(_ tree: TreePose, center: Vector) {
        let breath = tree.starReady ? 1 + 0.12 * sin(tree.chargeAge * 7) : 1
        let radius = (6 + 5 * tree.charge) * tree.scale * breath
        let light = tree.charge * tree.opacity * breath
        glow(at: center, width: radius * 3, height: radius * 3,
             color: gold, alpha: 0.48 * light, falloff: 1.8, layer: .additive)
        ring(at: center, radius: radius, width: 0.75 * tree.scale, alpha: 0.26 * light, layer: .additive)

        // One fleck starts inward every 120 ms, overlapping its predecessor near the star.
        let tick = tree.chargeAge / 0.12
        for previous in 0...1 {
            let index = floor(tick) - Double(previous)
            let travel = (tick - index) / 1.6
            guard index >= 0, travel < 1 else { continue }
            let angle = 2.399963 * index
            let direction = Vector(x: cos(angle), y: sin(angle))
            let point = center + direction * (24 * tree.scale * (1 - travel))
            let size = 3.4 * tree.scale
            glow(at: point, width: size, height: size, color: gold,
                 alpha: 0.54 * tree.charge * tree.opacity * sin(.pi * travel), falloff: 1.4, layer: .additive)
        }
    }

    private func starOffset(lit: Bool) -> Vector {
        let id: AtlasSprite = lit ? .nightTree : .dayTree
        return switch tiles[id.rawValue]?.art {
        case .glass: TreeArtRenderer.glassStarCenter
        case .pixel: TreeArtRenderer.pixelStarCenter
        case .procedural, nil: TreeArtRenderer.fallbackStarCenter
        }
    }

    private mutating func draw(_ text: TextPose, night: Bool, lightTime: Double) {
        let state = text.effect
        let cursor = text.cursor
        let s = text.scale
        let opacity = state.opacity * text.opacity
        let retreat = state.retreat
        let tap = state.tapAge.map { sin(.pi * $0 / 0.15) } ?? 0
        let angle = (state.vertical ? -Double.pi / 2 : 0) + text.angle
        let axis = Vector(x: 0, y: 1).rotated(by: angle)
        let clearance = state.vertical ? text.clearance.halfWidth : text.clearance.halfHeight
        let (id, glassTip, pixelTip, beamWidth, trim, color): (AtlasSprite, Double, Double, Double, Float, SIMD3<Float>)
        switch text.style {
        case .candle: (id, glassTip, pixelTip, beamWidth, trim, color) = (.candle, 0.47, 0.46, 2.4, 0, SIMD3(1, 0.90, 0.70))
        case .starPin: (id, glassTip, pixelTip, beamWidth, trim, color) = (.star, 0.39, 0.35, 1.8, 1, SIMD3(1, 0.81, 0.43))
        case .snowCap: (id, glassTip, pixelTip, beamWidth, trim, color) = (.snow, 0.46, 0.44, 2.0, 2, SIMD3(0.65, 0.91, 1))
        case .miniCompanion: (id, glassTip, pixelTip, beamWidth, trim, color) = (.pine, 0, 0, 1.8, 3, SIMD3(0.34, 0.78, 0.56))
        case .none: return
        }
        let tile = tiles[id.rawValue]
        let pixel = tile?.art == .pixel
        let tipHeight = pixel ? pixelTip : glassTip
        let length = (text.style == .candle ? 20.0 : 19.0) * s
        let artTip = tile.map { $0.bounds.height * tipHeight * s } ?? (length * 0.5 - 0.40 * s)
        let tip = cursor + axis * (text.drawsBeam ? artTip : clearance + 1.4 * s)

        if text.drawsBeam {
            if tile != nil {
                let fade = text.style == .starPin || text.style == .snowCap
                    ? (1 - state.opacity) * 0.60 + 0.58 * retreat : 0
                sprite(id, at: cursor, scale: s, angle: angle, alpha: text.opacity, adornmentFade: fade)
            } else {
                shape(.beam, at: cursor, width: 8 * s, height: length + 2 * s, angle: angle,
                      color: color, alpha: text.opacity, layer: .glass,
                      data: SIMD4(Float(beamWidth * s), Float(length), Float(s), trim))
            }
        }

        if let entry = state.scatterProgress, retreat < 0.01, text.style == .candle || text.style == .snowCap {
            let elapsed = entry * 0.36
            for index in 0..<6 {
                let side = Double(index) - 2.5
                let offset = Vector(x: side * (2.1 + elapsed * 13),
                                    y: -3.5 - Double(index % 3) * 3 - elapsed * 31)
                flake(index, at: tip + offset * s, scale: 0.17 * s,
                      angle: side * 0.43 + elapsed * side / 2.5 * .pi / 9,
                      alpha: opacity * sin(.pi * entry) * 0.83)
            }
        }

        switch text.style {
        case .candle:
            drawCandle(text, at: tip, night: night, opacity: opacity, tap: tap)

        case .starPin:
            let point = text.drawsBeam && tile != nil ? tip : tip + axis * (3.6 * s)
            let starAlpha = opacity * (1 - retreat * 0.74)
            if tile == nil {
                sprite(.fallbackStar, at: point, scale: (0.85 + 0.09 * tap) * s,
                       angle: angle + tap * 0.22, alpha: starAlpha)
            } else if !text.drawsBeam {
                sprite(.star, at: point - axis * artTip, scale: s, angle: angle,
                       alpha: starAlpha, crop: (pixel ? 0.65 : 0.79)...1)
            }
            let breath = 0.78 + 0.22 * sin(state.animationTime * 2.1)
            glow(at: point, width: 13 * s, height: 13 * s, color: gold,
                 alpha: starAlpha * breath * (night ? 0.39 : 0.24), falloff: 1.65, layer: .additive)
            if let releaseAge = state.releaseAge {
                let progress = releaseAge / 0.20
                for index in 0..<4 {
                    let ray = Double(index) * .pi / 2 + .pi / 4
                    let direction = Vector(x: cos(ray), y: sin(ray))
                    line(from: point + direction * (2.7 * s), to: point + direction * ((4.5 + progress * 3) * s),
                         colors: gold, alpha: opacity * (1 - progress), width: 0.65 * s, tipWidth: 0.15 * s,
                         layer: .additive)
                }
            }

        case .snowCap:
            let top = tile == nil || !text.drawsBeam ? tip + axis * (0.70 * s) : tip
            if tile == nil {
                let extraLayers = Int(min(2, state.snowAge / 5))
                for index in 0...extraLayers {
                    let lift = Double(index)
                    shape(.cap, at: top + axis * (lift * 0.60 * s), width: (7.8 - lift * 1.3) * s,
                          height: (3.5 - lift * 0.6) * s, angle: angle,
                          color: ice, alpha: opacity * (1 - retreat * 0.32), layer: .glass)
                }
            } else if !text.drawsBeam {
                sprite(.snow, at: top - axis * artTip, scale: s, angle: angle,
                       alpha: opacity * (1 - retreat * 0.32), crop: (pixel ? 0.79 : 0.85)...1)
            }
            drawCapSnow(state, at: top, scale: s, opacity: opacity)

        case .miniCompanion:
            let relative = text.companion - cursor
            let minX = text.drawsBeam ? 12 * s : max(12 * s, text.clearance.halfWidth + 3 * s)
            let offset = Vector(x: max(minX, relative.x) + retreat * 9 * s,
                                y: min(-5 * s, relative.y) + (3 * tap - retreat * 4) * s)
            let point = cursor + offset * max(1, (18 + 8.5 * retreat) * s / offset.length)
            draw(TreePose(position: point, angle: text.lean * 0.22, squash: 1, scale: 0.36 * s,
                          opacity: opacity * (1 - retreat * 0.68), hover: 0),
                 lit: night, time: lightTime, isCompanion: true)

        case .none:
            break
        }
    }

    private mutating func drawCandle(_ text: TextPose, at anchor: Vector, night: Bool, opacity: Double, tap: Double) {
        // Even with a horizontal beam, the flame rises in screen coordinates from the rotated wick.
        let state = text.effect
        let s = text.scale
        let time = state.animationTime
        let flameAlpha = opacity * (1 - state.retreat)
        if state.candle == .flame {
            let relight = state.releaseAge.map { sin(.pi * $0 / 0.20) } ?? 0
            let height = (8.6 * (1 + 0.04 * sin(.pi * time)) + 0.9 * tap + 0.8 * relight) * s
            let width = 8.1 * (1 + 0.02 * sin(.pi * time + 0.9)) * s
            let center = anchor + Vector(x: 0, y: height * 0.46)
            glow(at: center, width: 17 * s, height: 17 * s, color: SIMD3(1, 0.49, 0.12),
                 alpha: flameAlpha * ((night ? 0.45 : 0.21) + 0.12 * tap), falloff: 1.85, layer: .additive)
            shape(.flame, at: center, width: width, height: height, color: gold, alpha: flameAlpha,
                  layer: .glass, data: SIMD4(Float(text.lean), Float(time), night ? 0.35 : 0.93, 0))
            if text.allowsSparks, state.animating, state.retreat < 0.01 {
                drawSparks(at: anchor + Vector(x: 0, y: height * 0.91), text: text, alpha: flameAlpha)
            }
        } else if let smoke = state.smokeAge {
            for index in 0..<3 {
                let rise = (smoke - Double(index) * 0.038) / 0.24
                guard rise > 0, rise < 1 else { continue }
                let drift = sin(rise * 3.4 + Double(index)) * 2.2 + text.lean
                glow(at: anchor + Vector(x: drift, y: 1.7 + rise * 9) * s,
                     width: (2.1 + rise * 2.9) * s, height: (2.6 + rise * 3.1) * s,
                     color: night ? SIMD3(0.82, 0.84, 0.89) : SIMD3(0.29, 0.25, 0.24),
                     alpha: flameAlpha * (1 - rise) * 0.75, falloff: 0.9, layer: .glass)
            }
        }
        let ember = opacity * max(state.retreat, state.candle == .flame ? 0 : 0.64)
        glow(at: anchor, width: 3.8 * s, height: 2.4 * s, color: SIMD3(0.86, 0.25, 0.07),
             alpha: ember, falloff: 0.75, layer: .glass)
    }

    private mutating func drawSparks(at tip: Vector, text: TextPose, alpha: Double) {
        let time = text.effect.animationTime - 0.36
        guard time >= 0 else { return }
        let interval = 1.1
        let burst = Int(time / interval)
        let count = 1 + (burst % 2)
        let s = text.scale
        for index in 0..<count {
            let age = time.truncatingRemainder(dividingBy: interval) - Double(index) * 0.12
            guard age >= 0, age < 0.60 else { continue }
            let progress = age / 0.60
            let sway = sin(Double(burst) * 2.4 + Double(index) * 2 + progress * 2.8)
            let offset = Vector(x: sway * (0.8 + progress * 3.1) + text.lean * 2.2, y: 1.6 + 11 * progress)
            let fade = min(1, progress * 14) * pow(1 - progress, 1.5)
            glow(at: tip + offset * s, width: 2.2 * s, height: 3.1 * s, color: SIMD3(1, 0.69, 0.30),
                 alpha: 0.78 * alpha * fade, falloff: 1.3, layer: .additive)
        }
    }

    private mutating func drawCapSnow(_ state: TextInputEffect.Snapshot, at top: Vector, scale s: Double, opacity: Double) {
        guard state.retreat < 0.01 else { return }
        let age = state.snowAge
        let fall = age.truncatingRemainder(dividingBy: 3.5) / 0.55
        if state.animating, age >= 0.2, fall < 1 {
            let offset = Vector(x: 1.7 + sin(fall * .pi) * 1.7, y: 2.6 + (1 - fall) * 6)
            flake(0, at: top + offset * s, scale: 0.23 * s,
                  angle: fall * 0.55 * .pi / 9, alpha: opacity * (1 - fall))
        }
        if let scatter = state.tapAge ?? state.smokeAge {
            let progress = scatter / (state.tapAge == nil ? 0.30 : 0.15)
            for index in 0..<5 {
                let offset = Vector(x: (Double(index) - 2) * (1.1 + progress * 4), y: 2 + 8 * sin(progress * 2.5))
                let alpha = opacity * (1 - progress)
                sprite(.mist, at: top + offset * s, scale: (0.26 + progress * 0.20) * s, alpha: alpha * 0.95)
                flake(index, at: top + (offset + Vector(x: Double(index % 2), y: 1.5)) * s,
                      scale: 0.17 * s, angle: Double(index) + scatter * .pi / 9, alpha: alpha * 0.9)
            }
        }
    }

    private mutating func locateEffects(_ locate: ShakeLocate.Snapshot, tree: TreePose?, lit: Bool) {
        let point = CGPoint(x: locate.center.x, y: locate.center.y)
        let onScreen = frame.contains(point)
        let intensity = locate.intensity
        if locate.age < 0.40, locate.style == .snowGlobe || locate.reducedMotion {
            let p = locate.age / 0.40
            ring(at: locate.center, radius: 12 + 138 * (1 - pow(1 - p, 2)), width: 0.82,
                 alpha: (1 - p) * (locate.reducedMotion ? 0.46 : 0.80))
        }
        guard !locate.reducedMotion else { return }

        if locate.style == .polarisBeacon || locate.style == .snowGlobe {
            if !onScreen || (frame.width > 3000 && locate.style == .snowGlobe) {
                if locate.reversalAge < 0.20, locate.releaseAge == nil {
                    edgeGuide(toward: locate.center, alpha: intensity * (1 - locate.reversalAge / 0.20) * 0.52)
                }
            }
        }
        guard onScreen else { return }

        switch locate.style {
        case .snowGlobe:
            let treeScale = tree?.scale ?? locate.scale
            let height = customPointer?.height ?? TreeArtRenderer.treeHeight
            let radius = 10 + height * treeScale * 0.64
            let offset = customPointer?.globeCenter ?? Vector(x: 0.24 * height, y: -0.50 * height)
            let center = tree?.point(offset) ?? locate.center
            let diameter = 2 * (radius + 2)
            let glassData = SIMD4(Float(radius), Float(1 / backingScale), 0, 0)
            shape(.globeBack, at: center, width: diameter, height: diameter, color: ice,
                  alpha: intensity, data: glassData)
            glow(at: center + Vector(x: 0, y: -radius * 0.77), width: radius * 1.29, height: radius * 0.24,
                 color: SIMD3(0.045, 0.082, 0.13), alpha: intensity * 0.18, falloff: 1.45, layer: .back)
            shape(.globeGlass, at: center, width: diameter, height: diameter, color: ice,
                  alpha: intensity, layer: .glass, data: glassData)
            let settling = ease((locate.releaseAge ?? 0) / 1.2)
            let stir = (1 - exp(-12 * locate.reversalAge)) * exp(-3 * locate.reversalAge) * locate.direction
            for index in 0..<30 {
                let n = Double(index)
                let orbit = (0.18 + 0.72 * (n * 0.618).truncatingRemainder(dividingBy: 1)) * radius
                let angle = n * 2.399963 + locate.age * (1.35 + Double(index % 5) * 0.21) + stir * 3
                let offset = Vector(x: cos(angle) * orbit, y: sin(angle) * orbit)
                let landedX = cos(n * 1.74) * 0.70 * radius
                let bottom = -sqrt(max(0, radius * radius - landedX * landedX)) * 0.89
                let landed = Vector(x: landedX, y: bottom + Double(index % 4) * 2.0)
                let inside = offset + (landed - offset) * settling
                let depth = min(1, inside.length / radius)
                let lens = inside * (1.5 / radius * depth) * (index.isMultiple(of: 2) ? 1 : -1)
                let size = 0.15 + 0.19 * pow((n * 0.754878).truncatingRemainder(dividingBy: 1), 1.8)
                let spin = .pi / 9 * (index.isMultiple(of: 2) ? 1.0 : -1.0)
                flake(index % 14, at: center + inside + lens, scale: size,
                      angle: n * 2.399963 + locate.age * spin, alpha: intensity * (0.56 + Double(index % 4) * 0.10))
            }
        case .polarisBeacon:
            let center = tree?.point(customPointer?.accentCenter ?? starOffset(lit: lit)) ?? locate.center
            let star = Vector(x: center.x, y: max(frame.minY, center.y))
            let ends = [Vector(x: frame.minX, y: star.y), Vector(x: frame.maxX, y: star.y),
                        Vector(x: star.x, y: frame.minY), Vector(x: star.x, y: frame.maxY)]
            let reach = locate.releaseAge.map { 1 - ease($0 / 0.60) } ?? ease(locate.age / 0.18)
            for end in ends {
                line(from: star, to: star + (end - star) * reach,
                     colors: gold, alpha: 0.55 * intensity, width: 1.75, tipWidth: 0.20, fade: 1)
            }
        case .midnightSpotlight:
            let open = ease((locate.releaseAge ?? 0) / 0.60)
            let radius = 105 + 65 * intensity + open * hypot(frame.width, frame.height)
            let sample = locate.center - origin
            shape(.spotlight, at: Vector(x: frame.midX, y: frame.midY), width: frame.width, height: frame.height,
                  color: gold, alpha: intensity, data: SIMD4(Float(sample.x), Float(sample.y), Float(radius), Float(1 - open)))
        case .snowVortex, .off:
            break
        }
    }

    private mutating func edgeGuide(toward cursor: Vector, alpha: Double) {
        let dx = max(frame.minX - cursor.x, cursor.x - frame.maxX, 0)
        let dy = max(frame.minY - cursor.y, cursor.y - frame.maxY, 0)
        let edge: Int
        if dx >= dy {
            edge = cursor.x < frame.midX ? 0 : 1
        } else {
            edge = cursor.y < frame.midY ? 2 : 3
        }
        let height = min(480, frame.height * 0.68)
        let width = min(480, frame.width * 0.68)
        let y = min(frame.maxY - height / 2, max(frame.minY + height / 2, cursor.y))
        let x = min(frame.maxX - width / 2, max(frame.minX + width / 2, cursor.x))
        let centers = [Vector(x: frame.minX + 24, y: y), Vector(x: frame.maxX - 24, y: y),
                       Vector(x: x, y: frame.minY + 24), Vector(x: x, y: frame.maxY - 24)]
        let angles = [0.0, .pi, .pi / 2, -.pi / 2]
        shape(.screenEdge, at: centers[edge], width: 48, height: edge < 2 ? height : width,
              angle: angles[edge], color: gold, alpha: alpha)
    }

    private mutating func ring(at center: Vector, radius: Double, width: Double, alpha: Double, layer: Layer = .back) {
        shape(.ring, at: center, width: (radius + 4) * 2, height: (radius + 4) * 2,
              color: gold, alpha: alpha, layer: layer, data: SIMD4(Float(radius), Float(width), 0, 0))
    }

    private mutating func line(from start: Vector, to end: Vector, colors: SIMD3<Float>, alpha: Double,
                               width: Double, tipWidth: Double, fade: Float = 1.8, layer: Layer = .back) {
        let delta = end - start
        let length = delta.length
        guard length > 0.1 else { return }
        shape(.line, at: start + delta * 0.5, width: length, height: 2 * (max(width, tipWidth) + 1),
              angle: atan2(delta.y, delta.x), color: colors, alpha: alpha, layer: layer,
              data: SIMD4(fade, Float(width), Float(tipWidth), 0))
    }

    private mutating func flake(_ index: Int, at center: Vector, scale: Double, angle: Double, alpha: Double) {
        sprite(AtlasSprite.firstFlake.rawValue + index, at: center, scale: scale, squeeze: 1, angle: angle, alpha: alpha)
    }

    private mutating func sprite(_ id: AtlasSprite, at point: Vector, scale: Double, squeeze: Double = 1,
                                 angle: Double = 0, alpha: Double, crop: ClosedRange<Double> = 0...1,
                                 adornmentFade: Double = 0) {
        sprite(id.rawValue, at: point, scale: scale, squeeze: squeeze, angle: angle,
               alpha: alpha, crop: crop, adornmentFade: adornmentFade)
    }

    private mutating func sprite(_ index: Int, at point: Vector, scale: Double, squeeze: Double,
                                 angle: Double, alpha: Double, crop: ClosedRange<Double> = 0...1,
                                 adornmentFade: Double = 0) {
        guard alpha > 0.002, let tile = tiles[index] else { return }
        let bounds = tile.bounds
        let fraction = crop.upperBound - crop.lowerBound
        let midY = bounds.minY + bounds.height * (crop.lowerBound + fraction * 0.5)
        let offset = Vector(x: bounds.midX * scale, y: midY * scale * squeeze)
        var uv = tile.uv
        uv.y += uv.w * Float(crop.lowerBound)
        uv.w *= Float(fraction)
        if let item = instance(at: point + offset.rotated(by: angle), width: bounds.width * scale,
                               height: bounds.height * scale * squeeze * fraction, angle: angle, kind: 0,
                               data: uv, color: SIMD4(1, 1, 1, Float(alpha)), adornmentFade: Float(adornmentFade)) {
            draws.sprites.append(item)
        }
    }

    private mutating func glow(at center: Vector, width: Double, height: Double, angle: Double = 0,
                               color: SIMD3<Float>, alpha: Double, falloff: Float, layer: Layer) {
        shape(.glow, at: center, width: width, height: height, angle: angle, color: color, alpha: alpha,
              layer: layer, data: SIMD4(falloff, 0, 0, 0))
    }

    private mutating func shape(_ kind: Shape, at center: Vector, width: Double, height: Double, angle: Double = 0,
                                color: SIMD3<Float>, alpha: Double, layer: Layer = .back, data: SIMD4<Float> = .zero) {
        guard alpha > 0.002, let item = instance(at: center, width: width, height: height, angle: angle,
                                                kind: kind.rawValue, data: data,
                                                color: SIMD4(color.x, color.y, color.z, Float(alpha))) else { return }
        switch layer {
        case .back: draws.backShapes.append(item)
        case .additive: draws.frontAdditiveShapes.append(item)
        case .glass: draws.frontGlassShapes.append(item)
        }
    }

    private func instance(at center: Vector, width: Double, height: Double, angle: Double, kind: UInt32,
                          data: SIMD4<Float>, color: SIMD4<Float>, adornmentFade: Float = 0) -> MetalInstance? {
        let cosine = cos(angle)
        let sine = sin(angle)
        let halfWidth = (abs(cosine) * width + abs(sine) * height) / 2
        let halfHeight = (abs(sine) * width + abs(cosine) * height) / 2
        guard center.x + halfWidth >= frame.minX, center.x - halfWidth <= frame.maxX,
              center.y + halfHeight >= frame.minY, center.y - halfHeight <= frame.maxY else { return nil }
        let local = center - origin
        return MetalInstance(rect: SIMD4(Float(local.x), Float(local.y), Float(width), Float(height)),
                             basis: SIMD4(Float(cosine), Float(sine), Float(kind), adornmentFade), parameters: data, color: color)
    }

    private func ease(_ value: Double) -> Double {
        let x = min(1, max(0, value))
        return x * x * (3 - 2 * x)
    }
}

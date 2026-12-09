import AppKit
import CoreGraphics
import ImageIO
import OSLog
import PineCore

enum SpriteArt: Equatable {
    case procedural, glass, pixel
}

@MainActor
struct Sprite {
    let image: CGImage
    let bounds: CGRect
    let art: SpriteArt

    init(image: CGImage, bounds: CGRect, art: SpriteArt = .procedural) {
        self.image = image
        self.bounds = bounds
        self.art = art
    }
}

@MainActor
final class TreeArtRenderer {
    private static let log = Logger(subsystem: "app.pinepoints.macos", category: "sprites")
    static let treeHeight = 42.0
    static let glassStarCenter = Vector(x: 0.0371, y: -0.0992) * treeHeight
    static let pixelStarCenter = Vector(x: 0.0, y: -0.0938) * treeHeight
    static let fallbackStarCenter = Vector(x: 0, y: -4.6)
    private static let pixelTip = 3.5 / 23.0

    struct Atlas {
        let day: Sprite
        let night: Sprite
        let customDay: Sprite?
        let customNight: Sprite?
        let beams: [Sprite?]
        let fallbackStar: Sprite?
        let flakes: [Sprite]
        let sparkle: Sprite
        let comet: Sprite
        let mist: Sprite
    }

    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private var sparkleColor = CGColor(red: 1, green: 0.78, blue: 0.50, alpha: 1)
    private(set) var activePack: InstalledSpritePack?
    private var customDay: Sprite?
    private var customNight: Sprite?
    private var customBeams: [Sprite?] = []

    private lazy var dayTree = loadSprite("tree_day", height: Self.treeHeight, tipFraction: 16.0 / 179.0, art: .glass)
    private lazy var nightTree = loadSprite("tree_night", height: Self.treeHeight, tipFraction: 16.0 / 179.0, art: .glass)
    private lazy var beams = [
        loadSprite("beam_candle", height: 25, art: .glass),
        loadSprite("beam_star", height: 26, art: .glass),
        loadSprite("beam_snow", height: 24, art: .glass),
        loadSprite("beam_pine", height: 24, art: .glass),
    ]
    private lazy var pixelDayTree = loadSprite("pixel_tree_day", height: Self.treeHeight, tipFraction: Self.pixelTip, art: .pixel)
    private lazy var pixelNightTree = loadSprite("pixel_tree_night", height: Self.treeHeight, tipFraction: Self.pixelTip, art: .pixel)
    private lazy var pixelBeams = [
        loadSprite("pixel_beam_candle", height: 25, art: .pixel),
        loadSprite("pixel_beam_star", height: 26, art: .pixel),
        loadSprite("pixel_beam_snow", height: 24, art: .pixel),
        loadSprite("pixel_beam_pine", height: 24, art: .pixel),
    ]

    init() {
        refreshAccent()
    }

    func setActivePack(_ pack: InstalledSpritePack?) -> Bool {
        guard activePack != pack else { return false }
        activePack = pack
        customDay = nil
        customNight = nil
        customBeams.removeAll()
        guard let manifest = pack?.manifest, let directory = pack?.directory else { return true }

        do {
            let pointer = manifest.pointer
            let day = try loadCustomSprite(pointer.day, in: directory, style: manifest.style,
                                           height: pointer.height, hotspotX: pointer.hotspotX)
            let night = try pointer.night.map {
                try loadCustomSprite($0, in: directory, style: manifest.style,
                                     height: pointer.height, hotspotX: pointer.hotspotX)
            } ?? day
            let beams = manifest.beams
            let beamFiles = [beams?.candle, beams?.star, beams?.snow, beams?.pine]
            let overrides = try zip(beamFiles, [25.0, 26, 24, 24]).map { filename, height in
                try filename.map { try loadCustomSprite($0, in: directory, style: manifest.style, height: height) }
            }
            customDay = day
            customNight = night
            customBeams = overrides
        } catch {
            activePack = nil
            Self.log.warning("Could not load sprite pack \(manifest.id, privacy: .public): \(String(describing: error), privacy: .public)")
        }
        return true
    }

    private func loadCustomSprite(_ filename: String, in directory: URL, style: VisualStyle,
                                  height: Double, hotspotX: Double? = nil) throws -> Sprite {
        let image = try SpritePackStore.readPNG(filename, in: directory).image
        let maximum = style == .pixel ? 128 : 256
        let scale = min(1, Double(maximum) / Double(max(image.width, image.height)))
        let pixelWidth = max(1, Int((Double(image.width) * scale).rounded()))
        let pixelHeight = max(1, Int((Double(image.height) * scale).rounded()))
        guard let context = rgbaContext(width: pixelWidth, height: pixelHeight) else {
            throw CocoaError(.fileReadUnknown)
        }
        context.interpolationQuality = style == .pixel ? .none : .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        guard let decoded = context.makeImage() else { throw CocoaError(.fileReadUnknown) }
        let width = height * Double(image.width) / Double(image.height)
        let bounds = CGRect(x: -width * (hotspotX ?? 0.5), y: hotspotX == nil ? -height / 2 : -height,
                            width: width, height: height)
        return Sprite(image: decoded, bounds: bounds, art: style == .pixel ? .pixel : .glass)
    }

    private func beamSprites(fallingBackTo builtIn: [Sprite?]) -> [Sprite?] {
        guard !customBeams.isEmpty else { return builtIn }
        return zip(customBeams, builtIn).map { custom, fallback in custom ?? fallback }
    }

    @discardableResult
    func refreshAccent() -> Bool {
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB)
            ?? NSColor(srgbRed: 0.2, green: 0.51, blue: 0.98, alpha: 1)
        let next = color(accent.redComponent * 0.42 + 0.58,
                         accent.greenComponent * 0.42 + 0.76 * 0.58,
                         accent.blueComponent * 0.42 + 0.36 * 0.58)
        guard next != sparkleColor else { return false }
        sparkleColor = next
        return true
    }

    func atlas(scale: CGFloat) -> Atlas {
        let density = scale > 2 ? 3 : 2

        let flakes = (0..<14).map { variant in
            makeSprite(bounds: CGRect(x: -8, y: -8, width: 16, height: 16), density: density) {
                self.drawFlake(in: $0, variant: variant)
            }
        }
        let sparkle = makeSprite(bounds: CGRect(x: -7, y: -7, width: 14, height: 14), density: density) { c in
            self.glow(c, at: .zero, radius: 6, tint: self.sparkleColor, alpha: 0.51)
            c.addPath(self.starPath(center: .zero, tips: 4, outer: 4.8, inner: 1.15))
            c.setFillColor(self.sparkleColor)
            c.fillPath()
            c.setFillColor(self.color(1, 0.98, 0.88))
            c.fillEllipse(in: CGRect(x: -0.7, y: -0.7, width: 1.4, height: 1.4))
        }
        let comet = makeSprite(bounds: CGRect(x: -7, y: -7, width: 14, height: 14), density: density) { c in
            self.glow(c, at: .zero, radius: 6.8, tint: self.sparkleColor, alpha: 0.8)
            c.setFillColor(self.color(1, 0.98, 0.88))
            c.fillEllipse(in: CGRect(x: -1.8, y: -1.8, width: 3.6, height: 3.6))
        }
        let mist = makeSprite(bounds: CGRect(x: -8, y: -8, width: 16, height: 16), density: density) { c in
            self.glow(c, at: .zero, radius: 8, tint: self.color(0.92, 0.97, 1), alpha: 0.72)
        }
        let fallbackStar = beams[1] == nil
            ? makeSprite(bounds: CGRect(x: -5, y: -5, width: 10, height: 10), density: density) {
                self.drawStar(in: $0, center: .zero)
            }
            : nil
        return Atlas(day: dayTree ?? makeTree(density: density, night: false),
                     night: nightTree ?? makeTree(density: density, night: true),
                     customDay: customDay, customNight: customNight,
                     beams: beamSprites(fallingBackTo: beams), fallbackStar: fallbackStar,
                     flakes: flakes, sparkle: sparkle, comet: comet, mist: mist)
    }

    func pixelAtlas() -> Atlas {
        let crystalBounds = CGRect(x: -8, y: -8, width: 16, height: 16)
        let lightBounds = CGRect(x: -7, y: -7, width: 14, height: 14)
        let white = color(1, 1, 1)
        let iceOutline = color(30.0 / 255, 84.0 / 255, 118.0 / 255)
        let cream = color(1, 0.98, 0.83)
        let gold = color(1, 0.73, 0.26)
        let amber = color(0.63, 0.29, 0.07)
        let frost = color(0.60, 0.81, 0.92)

        let flakes = (0..<14).map { variant in
            let reach = 3 + variant / 7
            func core(_ x: Int, _ y: Int) -> Bool {
                let hi = max(abs(x), abs(y))
                let lo = min(abs(x), abs(y))
                guard hi <= reach else { return false }
                switch variant % 7 {
                case 0: return lo == 0 // Cross
                case 1: return hi == lo // Diagonal X
                case 2: return hi + lo == reach || hi == 0 // Diamond crystal
                case 3: return hi == reach && lo < reach || hi == reach - 1 && lo == hi // Frost ring
                case 4: return lo == 0 || lo == 1 && hi == reach - 1 // Forked snowflake
                case 5: return lo == 0 || hi == lo && hi < reach // Eight-point star
                default: return hi + lo == reach || lo == 0 && hi <= 1 // Cored diamond
                }
            }
            return makePixelSprite(width: 11, height: 11, bounds: crystalBounds) { column, row in
                let x = column - 5, y = row - 5
                if core(x, y) { return white }
                return core(x - 1, y) || core(x + 1, y) || core(x, y - 1) || core(x, y + 1) ? iceOutline : nil
            }
        }
        let sparkle = makePixelSprite(width: 9, height: 9, bounds: lightBounds) { x, y in
            let dx = abs(x - 4), dy = abs(y - 4)
            if dx + dy <= 1 { return cream }
            if min(dx, dy) == 0 || dx == 1 && dy == 1 { return sparkleColor }
            return nil
        }
        let comet = makePixelSprite(width: 7, height: 7, bounds: lightBounds) { x, y in
            switch abs(x - 3) + abs(y - 3) {
            case 0...1: return cream
            case 2: return gold
            case 3: return amber
            default: return nil
            }
        }
        let mist = makePixelSprite(width: 9, height: 9, bounds: crystalBounds) { x, y in
            let dx = abs(x - 4), dy = abs(y - 4)
            guard dx <= 4, dy <= 3, dx + dy <= 6 else { return nil }
            if dx + dy <= 3 { return (x + y).isMultiple(of: 3) ? frost : white }
            return (x + y).isMultiple(of: 2) ? frost : nil
        }
        let fallbackStar: Sprite?
        if pixelBeams[1] == nil {
            let rows = ["....g....", "....c....", "...gcg...", "gggcccggg", "agcccccga",
                        ".agcccga.", "..gcccg..", "..ga.ag..", ".ga...ag."].map(Array.init)
            fallbackStar = makePixelSprite(width: 9, height: 9, bounds: CGRect(x: -5, y: -5, width: 10, height: 10)) { x, y in
                switch rows[y][x] {
                case "c": cream
                case "g": gold
                case "a": amber
                default: nil
                }
            }
        } else {
            fallbackStar = nil
        }
        return Atlas(day: pixelDayTree ?? makePixelTree(night: false),
                     night: pixelNightTree ?? makePixelTree(night: true),
                     customDay: customDay, customNight: customNight,
                     beams: beamSprites(fallingBackTo: pixelBeams), fallbackStar: fallbackStar,
                     flakes: flakes, sparkle: sparkle, comet: comet, mist: mist)
    }

    private func makePixelTree(night: Bool) -> Sprite {
        let height = Self.treeHeight
        let width = height * 23 / 32
        let bounds = CGRect(x: -width * Self.pixelTip, y: -height, width: width, height: height)
        let keyline = color(0.04, 0.20, 0.17)
        let leaves = night ? color(0.10, 0.36, 0.28) : color(0.14, 0.52, 0.35)
        let highlight = night ? color(0.22, 0.52, 0.37) : color(0.32, 0.71, 0.48)
        let snow = color(0.83, 0.95, 1)
        let gold = color(1, 0.75, 0.26)
        let cream = color(1, 0.98, 0.83)
        let red = color(1, 0.29, 0.36)
        let blue = color(0.45, 0.88, 1)
        let trunk = color(0.52, 0.28, 0.14)
        let star = ["...g...", "..gcg..", "gggcggg", ".gcccg.", "..gcg..", "..g.g..", ".g...g."].map(Array.init)
        let tiers = [(top: 5, base: 15, center: 7, half: 6),
                     (top: 9, base: 22, center: 9, half: 8),
                     (top: 13, base: 29, center: 12, half: 10)]
        let jewels = [(7, 9, gold), (6, 13, red), (11, 13, blue), (13, 17, gold),
                      (7, 18, blue), (17, 22, red), (12, 23, blue), (7, 25, gold)]
        return makePixelSprite(width: 23, height: 32, bounds: bounds) { x, y in
            if y < star.count, x < star[y].count {
                if star[y][x] == "c" { return cream }
                if star[y][x] == "g" { return gold }
            }
            for tier in tiers where y >= tier.top && y <= tier.base {
                let spread = (y - tier.top) * tier.half / (tier.base - tier.top)
                let side = x - tier.center
                guard abs(side) <= spread else { continue }
                if let jewel = jewels.first(where: { $0.0 == x && $0.1 == y }) { return jewel.2 }
                if y == tier.base || abs(side) == spread { return keyline }
                if y == tier.base - 1, abs(side) >= 2 { return snow }
                return side < 0 ? highlight : leaves
            }
            if y >= 27, (11...14).contains(x) { return x == 14 ? keyline : trunk }
            return nil
        }
    }

    private func makePixelSprite(width: Int, height: Int, bounds: CGRect, pixel: (Int, Int) -> CGColor?) -> Sprite {
        let c = rgbaContext(width: width, height: height)!
        c.setAllowsAntialiasing(false)
        c.interpolationQuality = .none
        for y in 0..<height {
            for x in 0..<width {
                guard let tint = pixel(x, y) else { continue }
                c.setFillColor(tint)
                c.fill(CGRect(x: x, y: height - 1 - y, width: 1, height: 1))
            }
        }
        return Sprite(image: c.makeImage()!, bounds: bounds)
    }

    static func builtInSpriteURLs(_ name: String) -> [URL] {
        let relativePath = "Sprites/\(name).png"
        let project = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        return [Bundle.main.resourceURL?.appendingPathComponent(relativePath),
                project.appendingPathComponent("Assets/" + relativePath)].compactMap { $0 }
    }

    private func loadSprite(_ name: String, height: Double, tipFraction: Double? = nil, art: SpriteArt) -> Sprite? {
        for url in Self.builtInSpriteURLs(name) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            let width = height * Double(image.width) / Double(image.height)
            let bounds = CGRect(x: -width * (tipFraction ?? 0.5), y: tipFraction == nil ? -height / 2 : -height,
                                width: width, height: height)
            // Decode at the source size. The atlas reads the bytes in RGBA order.
            guard let context = rgbaContext(width: image.width, height: image.height) else { continue }
            if art == .pixel { context.interpolationQuality = .none }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard let decoded = context.makeImage() else { continue }
            return Sprite(image: decoded, bounds: bounds, art: art)
        }
        return nil
    }

    func statusIcon() -> NSImage {
        let icon = makeSprite(bounds: CGRect(x: -9, y: 0, width: 18, height: 18), density: 3) { c in
            let silhouette = CGMutablePath()
            silhouette.move(to: CGPoint(x: 0, y: 6.05))
            for point in [CGPoint(x: -3.75, y: 9.65), CGPoint(x: -2.35, y: 9.65),
                          CGPoint(x: -5.25, y: 12.45), CGPoint(x: -3.65, y: 12.45),
                          CGPoint(x: -6.65, y: 15.25), CGPoint(x: -1.10, y: 15.25),
                          CGPoint(x: -1.10, y: 17.0), CGPoint(x: 1.10, y: 17.0),
                          CGPoint(x: 1.10, y: 15.25), CGPoint(x: 6.65, y: 15.25),
                          CGPoint(x: 3.65, y: 12.45), CGPoint(x: 5.25, y: 12.45),
                          CGPoint(x: 2.35, y: 9.65), CGPoint(x: 3.75, y: 9.65)] {
                silhouette.addLine(to: point)
            }
            silhouette.closeSubpath()
            c.addPath(silhouette)
            c.addPath(self.starPath(center: CGPoint(x: 0, y: 3.40), tips: 5, outer: 2.50, inner: 1.12))
            c.setFillColor(CGColor(gray: 0, alpha: 1))
            c.fillPath()
        }
        let image = NSImage(cgImage: icon.image, size: NSSize(width: 18, height: 18))
        image.isTemplate = true
        image.accessibilityDescription = "PinePoints"
        return image
    }

    private func makeTree(density: Int, night: Bool) -> Sprite {
        makeSprite(bounds: CGRect(x: -16, y: 0, width: 32, height: Self.treeHeight), density: density) { c in
            self.drawTree(in: c, night: night)
            self.drawStar(in: c, center: CGPoint(x: 0, y: 4.6))
        }
    }

    private func drawStar(in c: CGContext, center: CGPoint) {
        let star = starPath(center: center, tips: 5, outer: 4.6, inner: 2.03)
        c.saveGState()
        c.addPath(star)
        c.clip()
        gradient(c, from: CGPoint(x: center.x - 2, y: center.y - 4.6),
                 to: CGPoint(x: center.x + 2.5, y: center.y + 4.1),
                 colors: [color(1, 1, 0.89), color(1, 0.83, 0.40), color(0.88, 0.43, 0.13)])
        c.addPath(star)
        c.setStrokeColor(color(0.68, 0.35, 0.076, alpha: 0.75))
        c.setLineWidth(0.54)
        c.strokePath()
        c.restoreGState()

        let facet = CGMutablePath()
        facet.move(to: CGPoint(x: center.x, y: center.y - 4.6))
        facet.addLine(to: center)
        facet.addLine(to: CGPoint(x: center.x - 4.34, y: center.y - 1.42))
        facet.closeSubpath()
        c.addPath(facet)
        c.setFillColor(color(1, 1, 0.96, alpha: 0.47))
        c.fillPath()
    }

    private func drawTree(in c: CGContext, night: Bool) {
        let trunk = CGRect(x: -1.7, y: 28.3, width: 3.4, height: 5.9)
        c.addPath(CGPath(roundedRect: trunk, cornerWidth: 0.95, cornerHeight: 0.95, transform: nil))
        c.setFillColor(night ? color(0.29, 0.15, 0.11) : color(0.46, 0.24, 0.13))
        c.setStrokeColor(color(0.16, 0.13, 0.12, alpha: 0.85))
        c.setLineWidth(0.48)
        c.drawPath(using: .fillStroke)
        c.setFillColor(color(0.90, 0.57, 0.27, alpha: 0.57))
        c.fill(CGRect(x: -0.96, y: 31.2, width: 0.42, height: 2.2))

        for (top, base, width) in [(14.6, 31.6, 14.2), (10.3, 25.2, 11.1), (6.6, 19.0, 7.8)] {
            drawTier(in: c, top: top, base: base, width: width, night: night)
            drawSnow(in: c, x: -width * 0.77, y: base - 1.60, length: width * 0.37, rise: 0.9)
            drawSnow(in: c, x: width * 0.41, y: base - 2.02, length: width * 0.34, rise: -0.32)

            let garland = CGMutablePath()
            garland.move(to: CGPoint(x: -width * 0.68, y: base - 3.8))
            garland.addQuadCurve(to: CGPoint(x: width * 0.64, y: base - 4.4),
                                 control: CGPoint(x: -width * 0.01, y: base + 0.25))
            c.addPath(garland)
            c.setLineCap(.round)
            c.setLineWidth(0.48)
            c.setStrokeColor(color(1, 0.73, 0.30, alpha: night ? 0.74 : 0.92))
            c.strokePath()
        }

        let red = color(1, 0.28, 0.29)
        let gold = color(1, 0.72, 0.19)
        let ice = color(0.36, 0.89, 0.98)
        let ornaments: [(Double, Double, Double, CGColor)] = [
            (-3.3, 14.6, 0.88, red), (2.6, 16.8, 0.82, gold),
            (-5.9, 21.6, 0.91, ice), (0.0, 21.0, 0.86, red), (6.1, 21.9, 0.92, gold),
            (-9.4, 28.2, 0.88, gold), (-4.6, 29.0, 0.97, red),
            (3.9, 28.8, 0.90, ice), (8.4, 27.9, 0.97, red),
        ]
        if night {
            for (x, y, radius, tint) in ornaments {
                glow(c, at: CGPoint(x: x, y: y), radius: radius * 4.6, tint: tint, alpha: 0.61)
            }
        }
        for (x, y, radius, tint) in ornaments {
            let bead = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
            c.setFillColor(tint)
            c.fillEllipse(in: bead)
            c.setStrokeColor(color(0.19, 0.13, 0.17, alpha: night ? 0.40 : 0.75))
            c.setLineWidth(0.30)
            c.strokeEllipse(in: bead)
            c.setFillColor(color(1, 1, 0.95, alpha: 0.91))
            c.fillEllipse(in: CGRect(x: x - radius * 0.5, y: y - radius * 0.54, width: 0.60, height: 0.52))
        }
    }

    private func drawTier(in c: CGContext, top: Double, base: Double, width: Double, night: Bool) {
        let tier = CGMutablePath()
        tier.move(to: CGPoint(x: 0, y: top))
        tier.addQuadCurve(to: CGPoint(x: width * 0.55, y: base - 5.0),
                          control: CGPoint(x: width * 0.20, y: base - 7.4))
        tier.addLine(to: CGPoint(x: width * 0.43, y: base - 4.55))
        tier.addQuadCurve(to: CGPoint(x: width, y: base - 1.0),
                          control: CGPoint(x: width * 0.76, y: base - 2.03))
        tier.addQuadCurve(to: CGPoint(x: width * 0.58, y: base),
                          control: CGPoint(x: width * 0.94, y: base + 0.18))
        tier.addLine(to: CGPoint(x: width * 0.55, y: base - 0.65))
        tier.addQuadCurve(to: CGPoint(x: -width * 0.55, y: base - 0.37),
                          control: CGPoint(x: -width * 0.04, y: base + 1.48))
        tier.addLine(to: CGPoint(x: -width * 0.66, y: base + 0.14))
        tier.addQuadCurve(to: CGPoint(x: -width, y: base - 1.0),
                          control: CGPoint(x: -width * 0.91, y: base + 0.17))
        tier.addQuadCurve(to: CGPoint(x: -width * 0.41, y: base - 4.95),
                          control: CGPoint(x: -width * 0.67, y: base - 2.18))
        tier.addLine(to: CGPoint(x: -width * 0.57, y: base - 5.03))
        tier.addQuadCurve(to: CGPoint(x: 0, y: top),
                          control: CGPoint(x: -width * 0.24, y: base - 7.60))
        tier.closeSubpath()

        c.saveGState()
        c.addPath(tier)
        c.clip()
        let greens = night
            ? [color(0.25, 0.57, 0.42), color(0.064, 0.32, 0.27), color(0.026, 0.16, 0.16)]
            : [color(0.43, 0.75, 0.52), color(0.11, 0.52, 0.34), color(0.027, 0.29, 0.24)]
        gradient(c, from: CGPoint(x: -width * 0.73, y: top), to: CGPoint(x: width * 0.48, y: base), colors: greens)

        c.setStrokeColor(color(0.80, 1, 0.91, alpha: night ? 0.24 : 0.44))
        c.setLineWidth(0.45)
        for fraction in [0.26, 0.52, 0.78] {
            c.move(to: CGPoint(x: -width * fraction, y: base - 1.2))
            c.addQuadCurve(to: CGPoint(x: -width * fraction * 0.33, y: base - 4.2),
                           control: CGPoint(x: -width * fraction * 0.70, y: base - 2.0))
        }
        c.strokePath()
        c.restoreGState()

        c.addPath(tier)
        c.setStrokeColor(color(0.02, 0.18, 0.14, alpha: 0.88))
        c.setLineWidth(0.54)
        c.setLineJoin(.round)
        c.strokePath()
    }

    private func drawSnow(in c: CGContext, x: Double, y: Double, length: Double, rise: Double) {
        let cap = CGMutablePath()
        cap.move(to: CGPoint(x: x, y: y))
        cap.addQuadCurve(to: CGPoint(x: x + length, y: y + rise),
                         control: CGPoint(x: x + length * 0.44, y: y - 1.45))
        cap.addQuadCurve(to: CGPoint(x: x, y: y),
                         control: CGPoint(x: x + length * 0.24, y: y + 0.96))
        c.addPath(cap)
        c.setFillColor(color(0.88, 0.97, 1, alpha: 0.93))
        c.fillPath()
    }

    private func drawFlake(in c: CGContext, variant: Int) {
        let reach = 5.0 + Double(variant % 5) * 0.41
        let twig = 1.1 + Double(variant % 4) * 0.31
        let count = 1 + variant % 3
        let path = CGMutablePath()
        for arm in 0..<6 {
            let angle = Double(arm) * .pi / 3 - .pi / 2
            let axis = CGPoint(x: cos(angle), y: sin(angle))
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: axis.x * reach, y: axis.y * reach))
            for index in 0..<count {
                let distance = reach * (0.40 + Double(index) * 0.19)
                for side in [-1.0, 1.0] {
                    let branchAngle = angle + side * (0.66 + Double(variant % 6) * 0.12)
                    let origin = CGPoint(x: axis.x * distance, y: axis.y * distance)
                    let length = twig * (1 - Double(index) * 0.17)
                    path.move(to: origin)
                    path.addLine(to: CGPoint(x: origin.x + cos(branchAngle) * length,
                                             y: origin.y + sin(branchAngle) * length))
                }
            }
        }
        if variant.isMultiple(of: 2) {
            let radius = 1.42 + Double(variant % 3) * 0.29
            for corner in 0..<6 {
                let angle = Double(corner) * .pi / 3 - .pi / 2
                let point = CGPoint(x: radius * cos(angle), y: radius * sin(angle))
                if corner == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }

        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.addPath(path)
        c.setLineWidth(1.59)
        c.setStrokeColor(color(0.12, 0.33, 0.46, alpha: 0.55))
        c.strokePath()
        c.addPath(path)
        c.setLineWidth(0.97)
        c.setStrokeColor(color(0.94, 0.99, 1))
        c.strokePath()
    }

    private func starPath(center: CGPoint, tips: Int, outer: Double, inner: Double) -> CGPath {
        let path = CGMutablePath()
        for index in 0..<(tips * 2) {
            let angle = Double(index) * .pi / Double(tips) - .pi / 2
            let radius = index.isMultiple(of: 2) ? outer : inner
            let point = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    private func rgbaContext(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: colorSpace, bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                      | CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private func makeSprite(bounds: CGRect, density: Int, draw: (CGContext) -> Void) -> Sprite {
        let scale = CGFloat(density)
        // All call sites use small, fixed-size sprite bounds.
        let c = rgbaContext(width: Int(bounds.width * scale), height: Int(bounds.height * scale))!
        c.scaleBy(x: scale, y: scale)
        c.translateBy(x: -bounds.minX, y: bounds.maxY)
        c.scaleBy(x: 1, y: -1)
        c.setAllowsAntialiasing(true)
        draw(c)
        let displayBounds = CGRect(x: bounds.minX, y: -bounds.maxY, width: bounds.width, height: bounds.height)
        return Sprite(image: c.makeImage()!, bounds: displayBounds)
    }

    private func color(_ red: Double, _ green: Double, _ blue: Double, alpha: Double = 1) -> CGColor {
        CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    private func gradient(_ c: CGContext, from: CGPoint, to: CGPoint, colors: [CGColor]) {
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: nil) else { return }
        c.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private func glow(_ c: CGContext, at center: CGPoint, radius: Double, tint: CGColor, alpha: Double) {
        let colors = [tint.copy(alpha: alpha)!, tint.copy(alpha: alpha * 0.34)!, tint.copy(alpha: 0)!]
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: [0, 0.42, 1])
        else { return }
        c.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                             endCenter: center, endRadius: radius, options: [])
    }
}

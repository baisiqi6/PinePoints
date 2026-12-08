import Testing
import PineCore

@Test func groundUsesBottomDockOrTwoPhysicalPixelInset() {
    let bottomDock = GroundLine(minX: -600, maxX: 0, bottom: 200, visibleBottom: 254, backingScale: 2)
    let sideDock = GroundLine(minX: -600, maxX: 0, bottom: 200, visibleBottom: 200, backingScale: 2)
    let sliver = GroundLine(minX: -600, maxX: 0, bottom: 200, visibleBottom: 201, backingScale: 1)
    #expect(bottomDock.height == 254)
    #expect(sideDock.height == 201)
    #expect(sliver.height == 202)
}

@Test func groundCollisionInterpolatesAcrossSkippedFrames() {
    let ground = GroundLine(minX: 0, maxX: 200, bottom: 0, visibleBottom: 0, backingScale: 2)
    let hit = ground.crossing(from: .init(x: -20, y: 10), to: .init(x: 20, y: -8))
    #expect(abs((hit?.x ?? 0) - 0) < 0.0001)
    #expect(hit?.y == 1)
    #expect(ground.crossing(from: .init(x: -30, y: 10), to: .init(x: -10, y: -8)) == nil)
    #expect(ground.crossing(from: .init(x: 30, y: -8), to: .init(x: 30, y: 10)) == nil)
}

@Test func snowAccumulatesLocallyAtCappedHeightAndMelts() {
    var snow = SnowBank(width: 120, maximumDepth: 2)
    for _ in 0..<80 { snow.deposit(at: 50, amount: 0.4) }
    let highest = snow.depths.max() ?? 0
    #expect(highest == 2)
    #expect(snow.depths.first == 0 && snow.depths.last == 0)
    snow.melt(dt: 10)
    #expect((snow.depths.max() ?? 0) == 1)
    snow.melt(dt: 10)
    #expect(snow.isEmpty)
}

@Test func movingNearGroundSweepsPathAndFarAwayMovementLeavesSnow() {
    let ground = GroundLine(minX: -100, maxX: 100, bottom: 50, visibleBottom: 50, backingScale: 2)
    var snow = SnowBank(width: 200, maximumDepth: 2)
    for x in stride(from: 10.0, to: 200, by: 4) { snow.deposit(at: x, amount: 1) }
    let original = snow.depths
    #expect(ground.sweepRange(from: .init(x: -60, y: 70), to: .init(x: 0, y: 70)) == nil)
    let near = ground.sweepRange(from: .init(x: -60, y: 59), to: .init(x: 0, y: 59))
    if let near { #expect(snow.sweep(near) > 0) } else { Issue.record("Missing sweep range") }
    #expect(snow.depths[17] < original[17])
    #expect(snow.depths[46] == original[46])
    #expect(ground.sweepRange(from: .init(x: 200, y: 59), to: .init(x: 300, y: 59)) == nil)
}

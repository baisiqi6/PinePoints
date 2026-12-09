import Testing
import PineCore

@Test func textCursorIsImmediateAndOnlyScatterDebounces() {
    var effect = TextInputEffect()
    effect.observe(.textInput(vertical: false), at: 0)
    #expect(effect.snapshot(at: 0)?.vertical == false)
    #expect(effect.snapshot(at: 0.059)?.scatterProgress == nil)
    effect.observe(.textInput(vertical: false), at: 0.060)
    #expect(effect.snapshot(at: 0.060)?.scatterProgress == 0)

    effect.observe(.arrow, at: 1)
    #expect(effect.snapshot(at: 1) == nil)
}

@Test func quickGlanceDoesNotScatterAndOrientationUpdatesWithoutAGap() {
    var effect = TextInputEffect()
    effect.observe(.textInput(vertical: false), at: 0)
    effect.observe(.textInput(vertical: true), at: 0.03)
    #expect(effect.snapshot(at: 0.03)?.vertical == true)
    #expect(effect.snapshot(at: 0.03)?.scatterProgress == nil)
    effect.clicked(at: 0.04)
    #expect(effect.snapshot(at: 0.04)?.tapAge == 0)
    effect.observe(.arrow, at: 0.05)
    #expect(effect.snapshot(at: 0.05) == nil)
}

@Test func quickTextReentrySkipsScatterAndRetainsVerticalOrientation() {
    var effect = TextInputEffect()
    enterText(&effect)
    effect.observe(.arrow, at: 1)
    effect.observe(.textInput(vertical: true), at: 1.25)
    let frame = effect.snapshot(at: 1.32)
    #expect(frame?.vertical == true)
    #expect(frame?.scatterProgress == nil)
}

@Test func textDecorationDimsAndFreezesAfterIdleThenWakesOnMotion() {
    var effect = TextInputEffect()
    enterText(&effect)
    #expect(effect.snapshot(at: 1.50)?.opacity == 1)
    #expect((effect.snapshot(at: 1.66)?.opacity ?? 0) > 0.55)
    let resting = effect.snapshot(at: 1.8)
    #expect(resting?.opacity == 0.55)
    #expect(resting?.animating == false)
    #expect(effect.snapshot(at: 9)?.animationTime == resting?.animationTime)
    effect.moved(at: 9)
    #expect(effect.snapshot(at: 9)?.opacity == 1)
}

@Test func draggingTakesEightyMillisecondsToGiveWayAndReleaseRecovers() {
    var effect = TextInputEffect()
    enterText(&effect)
    effect.setDragging(true, at: 1)
    #expect((effect.snapshot(at: 1.04)?.retreat ?? 0) > 0)
    #expect((effect.snapshot(at: 1.079)?.retreat ?? 1) < 1)
    #expect(effect.snapshot(at: 1.081)?.retreat == 1)
    effect.setDragging(false, at: 1.1)
    #expect(effect.snapshot(at: 1.15)?.releaseAge != nil)
    #expect(effect.snapshot(at: 1.19)?.retreat == 0)
}

@Test func fastCandleMotionProducesSmokeAndSlowingRelightsIt() {
    var effect = TextInputEffect()
    enterText(&effect)
    effect.moved(at: 1, speed: 1_800)
    #expect(effect.snapshot(at: 1.1)?.candle == .smoke)
    effect.moved(at: 1.1, speed: 100)
    #expect(effect.snapshot(at: 1.29)?.candle == .smoke)
    #expect(effect.snapshot(at: 1.31)?.candle == .flame)
    effect.moved(at: 2, speed: 1_800)
    effect.moved(at: 2.31, speed: 1_800)
    #expect(effect.snapshot(at: 2.32)?.candle == .out)
    #expect(effect.snapshot(at: 2.50)?.candle == .flame)
}

@Test func beamClearanceScalesWithOrientationAndCursorSize() {
    let horizontal = BeamClearance(vertical: false, width: 16, height: 24, scale: 2)
    #expect(horizontal.halfWidth == 6)
    #expect(horizontal.halfHeight == 28)
    let vertical = BeamClearance(vertical: true, width: 24, height: 16, scale: 2)
    #expect(vertical.halfWidth == 28)
    #expect(vertical.halfHeight == 6)
}

private func enterText(_ effect: inout TextInputEffect) {
    effect.observe(.textInput(vertical: false), at: 0)
    effect.observe(.textInput(vertical: false), at: 0.06)
}

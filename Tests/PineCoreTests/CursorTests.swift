import Testing
import PineCore

@Test func visualStylesUseStablePreferenceValues() {
    #expect(VisualStyle.allCases == [.glass, .pixel])
    #expect(VisualStyle.glass.rawValue == "glass")
    #expect(VisualStyle.pixel.rawValue == "pixel")
    #expect(VisualStyle(rawValue: "glass") == .glass)
    #expect(VisualStyle(rawValue: "pixel") == .pixel)
    #expect(VisualStyle(rawValue: "unknown") == nil)
}

@Test func classifiesBothTextOrientationsAndUnknownGeometry() {
    let arrow = CursorSignature(width: 20, height: 24, hotX: 1, hotY: 1)
    let hand = CursorSignature(width: 20, height: 24, hotX: 5, hotY: 1)
    let beam = CursorSignature(width: 16, height: 24, hotX: 8, hotY: 12)
    let vertical = CursorSignature(width: 24, height: 16, hotX: 12, hotY: 8)
    let classifier = CursorClassifier(arrow: arrow, hand: hand, beams: [beam, vertical])

    #expect(classifier.classify(arrow) == .arrow)
    #expect(classifier.classify(hand) == .pointingHand)
    #expect(classifier.classify(beam) == .textInput(vertical: false))
    #expect(classifier.classify(vertical) == .textInput(vertical: true))
    #expect(classifier.classify(nil) == .other)
    #expect(classifier.classify(.init(width: 20, height: 24, hotX: 10, hotY: 12)) == .other)
    #expect(CursorClassifier(arrow: arrow, hand: hand, beams: [arrow]).classify(arrow) == .textInput(vertical: false))
}

@Test func cursorPolicyUsesTreesOnlyForArrowAndHand() {
    let active = ScenePolicy(enabled: true, menuOpen: false, cursor: .arrow, quiet: false)
    #expect(active.showsTree && active.animates && active.wantsHiddenCursor)
    let hand = ScenePolicy(enabled: true, menuOpen: false, cursor: .pointingHand, quiet: false)
    #expect(hand.showsTree && hand.animates && hand.wantsHiddenCursor)
    for cursor in [CursorKind.textInput(vertical: false), .other] {
        let yielding = ScenePolicy(enabled: true, menuOpen: false, cursor: cursor, quiet: false)
        #expect(!yielding.showsTree && !yielding.animates && !yielding.wantsHiddenCursor)
    }
    let quiet = ScenePolicy(enabled: true, menuOpen: false, cursor: .arrow, quiet: true)
    #expect(quiet.showsTree && !quiet.animates && quiet.wantsHiddenCursor)
    let paused = ScenePolicy(enabled: false, menuOpen: false, cursor: .arrow, quiet: false)
    let menu = ScenePolicy(enabled: true, menuOpen: true, cursor: .arrow, quiet: false)
    #expect(!paused.showsTree && !paused.wantsHiddenCursor)
    #expect(!menu.showsTree && !menu.wantsHiddenCursor)
}

@Test(arguments: [false, true]) func textReplacementRespectsStyleAndMenu(vertical: Bool) {
    let beam = CursorKind.textInput(vertical: vertical)
    for enabled in [false, true] {
        for menuOpen in [false, true] {
            for replaces in [false, true] {
                let state = ScenePolicy(enabled: enabled, menuOpen: menuOpen, cursor: beam,
                                        quiet: true, replacesTextCursor: replaces)
                let wantsReplacement = enabled && !menuOpen && replaces
                #expect(state.showsTextCursor == wantsReplacement)
                #expect(state.wantsHiddenCursor == wantsReplacement)
                #expect(!state.showsTree && !state.animates)
            }
        }
    }
    for cursor in [CursorKind.arrow, .pointingHand, .other] {
        let state = ScenePolicy(enabled: true, menuOpen: false, cursor: cursor,
                                quiet: false, replacesTextCursor: true)
        #expect(!state.showsTextCursor)
        #expect(state.wantsHiddenCursor == (cursor != .other))
    }
}

@Test func cursorStabilityHoldsArrowUntilItReturns() {
    var stability = CursorStability()
    #expect(stability.resolve(.arrow, holdingAllowed: true, time: 0) == .arrow)
    #expect(stability.resolve(.other, holdingAllowed: true, time: 0.125) == .arrow)
    #expect(stability.isHoldingOther)
    #expect(stability.resolve(.other, holdingAllowed: true, time: 0.184) == .arrow)
    #expect(stability.resolve(.arrow, holdingAllowed: true, time: 0.184) == .arrow)
    #expect(!stability.isHoldingOther)
}

@Test(arguments: [false, true]) func cursorStabilityHoldsTextInput(vertical: Bool) {
    var stability = CursorStability()
    let beam = CursorKind.textInput(vertical: vertical)
    #expect(stability.resolve(beam, holdingAllowed: true, time: 0) == beam)
    #expect(stability.resolve(.other, holdingAllowed: true, time: 0.125) == beam)
    #expect(stability.resolve(.other, holdingAllowed: true, time: 0.184) == beam)
    #expect(stability.isHoldingOther)
}

@Test func cursorStabilityYieldsAtGraceDeadline() {
    var stability = CursorStability()
    #expect(stability.resolve(.arrow, holdingAllowed: true, time: 0) == .arrow)
    #expect(stability.resolve(.other, holdingAllowed: true, time: 0.125) == .arrow)
    #expect(stability.resolve(.other, holdingAllowed: true, time: 0.184) == .arrow)
    #expect(stability.resolve(.other, holdingAllowed: true, time: 0.185) == .other)
    #expect(!stability.isHoldingOther)
    #expect(stability.resolve(.other, holdingAllowed: true, time: 0.186) == .other)
}

@Test func cursorStabilityYieldsImmediatelyWhenHoldingBecomesDisallowed() {
    var stability = CursorStability()
    #expect(stability.resolve(.arrow, holdingAllowed: true, time: 0) == .arrow)
    #expect(stability.resolve(.other, holdingAllowed: true, time: 0.125) == .arrow)
    #expect(stability.isHoldingOther)
    #expect(stability.resolve(.other, holdingAllowed: false, time: 0.125) == .other)
    #expect(!stability.isHoldingOther)
    #expect(stability.resolve(.other, holdingAllowed: true, time: 0.126) == .other)
}

@Test func cursorStabilityDoesNotHoldWithoutAManagedCursor() {
    var stability = CursorStability()
    #expect(stability.resolve(.other, holdingAllowed: true, time: 0) == .other)
    #expect(!stability.isHoldingOther)
    #expect(stability.resolve(.arrow, holdingAllowed: true, time: 0.125) == .arrow)
    #expect(stability.resolve(.other, holdingAllowed: true, time: 0.15) == .arrow)
    #expect(stability.isHoldingOther)

    stability.reset()
    #expect(!stability.isHoldingOther)
    #expect(stability.resolve(.other, holdingAllowed: true, time: 0.16) == .other)
    #expect(!stability.isHoldingOther)
}

@Test func visibilityBalancesSuccessfulChangesAndRehidesImmediately() {
    var ownership = CursorOwnership()
    #expect(ownership.action(wantsHidden: true, time: 1) == .hide)
    // A failed hide leaves no show owed.
    #expect(ownership.action(wantsHidden: false, time: 1.1) == nil)
    ownership.complete(.hide, time: 1.1)
    #expect(ownership.isHiddenByUs)
    #expect(ownership.action(wantsHidden: true, time: 99) == nil)
    #expect(ownership.action(wantsHidden: false, time: 1.1) == .show)
    // A failed show leaves the restore pending.
    #expect(ownership.action(wantsHidden: false, time: 1.2) == .show)
    ownership.complete(.show, time: 1.2)
    #expect(!ownership.isHiddenByUs)
    #expect(ownership.action(wantsHidden: false, time: 1.21) == nil)
    #expect(ownership.action(wantsHidden: true, time: 1.21) == .hide)
}

@Test func externalCursorVisibilityRehidesAfterInitialDelayThenBacksOff() {
    var ownership = CursorOwnership()
    ownership.complete(.hide, time: 0)

    #expect(ownership.action(wantsHidden: true, systemVisible: true, time: 0.02) == nil)
    #expect(ownership.action(wantsHidden: true, systemVisible: true, time: 0.03) == nil)
    #expect(ownership.action(wantsHidden: true, systemVisible: false, time: 0.03125) == nil)
    #expect(ownership.action(wantsHidden: true, systemVisible: true, time: 0.03125) == .rehide)

    ownership.complete(.rehide, time: 0.03125)
    #expect(ownership.isHiddenByUs)
    #expect(ownership.action(wantsHidden: true, systemVisible: true, time: 0.10) == nil)
    #expect(ownership.action(wantsHidden: true, systemVisible: true, time: 0.28125) == nil)
    #expect(ownership.action(wantsHidden: true, systemVisible: true, time: 0.296875) == .rehide)
    ownership.complete(.rehide, time: 0.296875)

    #expect(ownership.action(wantsHidden: false, time: 0.30) == .show)
    ownership.complete(.show, time: 0.30)
    #expect(ownership.action(wantsHidden: true, time: 0.3125) == .hide)
    ownership.complete(.hide, time: 0.3125)
    #expect(ownership.action(wantsHidden: true, systemVisible: true, time: 0.34375) == .rehide)
}

@Test func releasingCursorOwnershipBypassesRehideDebounce() {
    var ownership = CursorOwnership()
    ownership.complete(.hide, time: 1)

    #expect(ownership.action(wantsHidden: false, systemVisible: true, time: 1.01) == .show)
    #expect(ownership.action(wantsHidden: false, systemVisible: true, time: 1.50) == .show)
    ownership.complete(.show, time: 1.50)
    #expect(ownership.action(wantsHidden: false, systemVisible: true, time: 1.51) == nil)
}

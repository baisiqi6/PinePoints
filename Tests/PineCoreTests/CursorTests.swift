import Testing
import PineCore

@Test func bothTextCursorsYieldAndUnrecognizedGeometryStaysNative() {
    let arrow = CursorSignature(width: 20, height: 24, hotX: 1, hotY: 1)
    let hand = CursorSignature(width: 20, height: 24, hotX: 5, hotY: 1)
    let beam = CursorSignature(width: 16, height: 24, hotX: 8, hotY: 12)
    let vertical = CursorSignature(width: 24, height: 16, hotX: 12, hotY: 8)
    let classifier = CursorClassifier(arrow: arrow, hand: hand, beams: [beam, vertical])

    #expect(classifier.classify(arrow) == .arrow)
    #expect(classifier.classify(hand) == .pointingHand)
    #expect(classifier.classify(beam) == .textInput)
    #expect(classifier.classify(vertical) == .textInput)
    #expect(classifier.classify(nil) == .other)
    #expect(classifier.classify(.init(width: 20, height: 24, hotX: 10, hotY: 12)) == .other)
    #expect(CursorClassifier(arrow: arrow, hand: hand, beams: [arrow]).classify(arrow) == .textInput)
}

@Test func cursorPolicyOnlyReplacesArrowAndHand() {
    let active = ScenePolicy(enabled: true, menuOpen: false, cursor: .arrow, quiet: false)
    #expect(active.showsTree && active.animates && active.wantsHiddenCursor)
    let hand = ScenePolicy(enabled: true, menuOpen: false, cursor: .pointingHand, quiet: false)
    #expect(hand.showsTree && hand.animates && hand.wantsHiddenCursor)
    for cursor in [CursorKind.textInput, .other] {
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

@Test func visibilityBalancesOnlySuccessfulChangesAndDebouncesRehide() {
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
    #expect(ownership.action(wantsHidden: true, time: 1.29) == nil)
    #expect(ownership.action(wantsHidden: true, time: 1.52) == .hide)
}

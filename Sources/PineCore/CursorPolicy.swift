import Foundation

public enum CursorKind: Equatable {
    case arrow, pointingHand, textInput, other
}

public struct CursorSignature: Equatable {
    public let width: Double
    public let height: Double
    public let hotX: Double
    public let hotY: Double

    public init(width: Double, height: Double, hotX: Double, hotY: Double) {
        self.width = width
        self.height = height
        self.hotX = hotX
        self.hotY = hotY
    }
}

public struct CursorClassifier {
    private let arrow: CursorSignature
    private let hand: CursorSignature
    private let beams: [CursorSignature]

    public init(arrow: CursorSignature, hand: CursorSignature, beams: [CursorSignature]) {
        self.arrow = arrow
        self.hand = hand
        self.beams = beams
    }

    public func classify(_ signature: CursorSignature?) -> CursorKind {
        guard let signature else { return .other }
        if beams.contains(signature) { return .textInput }
        if signature == arrow { return .arrow }
        if signature == hand { return .pointingHand }
        return .other
    }
}

public struct ScenePolicy: Equatable {
    public let showsTree: Bool
    public let animates: Bool
    public let wantsHiddenCursor: Bool

    public init(enabled: Bool, menuOpen: Bool, cursor: CursorKind, quiet: Bool) {
        showsTree = enabled && !menuOpen && (cursor == .arrow || cursor == .pointingHand)
        animates = showsTree && !quiet
        wantsHiddenCursor = showsTree
    }
}

public struct CursorOwnership {
    public enum Action: Equatable {
        case hide, show
    }

    public private(set) var isHiddenByUs = false
    private var lastShow = -Double.infinity

    public init() {}

    public func action(wantsHidden: Bool, time: Double) -> Action? {
        guard wantsHidden != isHiddenByUs else { return nil }
        if !wantsHidden { return .show }
        // WindowServer can apply a successful show asynchronously.
        return time - lastShow > 0.30 ? .hide : nil
    }

    public mutating func complete(_ action: Action, time: Double) {
        isHiddenByUs = action == .hide
        if action == .show { lastShow = time }
    }
}

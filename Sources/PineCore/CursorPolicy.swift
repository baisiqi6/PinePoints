import Foundation

public enum VisualStyle: String, CaseIterable, Sendable {
    case glass, pixel
}

public enum CursorKind: Equatable {
    case arrow, pointingHand, textInput(vertical: Bool), other

    public var textOrientation: Bool? {
        if case let .textInput(vertical) = self { return vertical }
        return nil
    }
}

public struct CursorStability {
    public static let edgeGrace = 0.06

    private var lastManaged: CursorKind?
    private var otherSince: Double?

    public init() {}

    public var isHoldingOther: Bool { otherSince != nil }

    public mutating func resolve(_ raw: CursorKind, holdingAllowed: Bool, time: Double) -> CursorKind {
        if raw != .other {
            lastManaged = raw
            otherSince = nil
            return raw
        }
        guard holdingAllowed, let lastManaged else {
            reset()
            return .other
        }
        let start = otherSince ?? time
        otherSince = start
        if time - start < Self.edgeGrace { return lastManaged }
        reset()
        return .other
    }

    public mutating func reset() {
        lastManaged = nil
        otherSince = nil
    }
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
        if let index = beams.firstIndex(of: signature) { return .textInput(vertical: index == 1) }
        if signature == arrow { return .arrow }
        if signature == hand { return .pointingHand }
        return .other
    }
}

public struct ScenePolicy: Equatable {
    public let showsTree: Bool
    public let showsTextCursor: Bool
    public let animates: Bool
    public let wantsHiddenCursor: Bool

    public init(enabled: Bool, menuOpen: Bool, cursor: CursorKind, quiet: Bool, replacesTextCursor: Bool = false) {
        showsTree = enabled && !menuOpen && (cursor == .arrow || cursor == .pointingHand)
        showsTextCursor = enabled && !menuOpen && cursor.textOrientation != nil && replacesTextCursor
        animates = showsTree && !quiet
        wantsHiddenCursor = showsTree || showsTextCursor
    }
}

public struct CursorOwnership {
    public enum Action: Equatable {
        case hide, show, rehide
    }

    public static let initialRehideDelay = 0.03
    public static let repeatedRehideBackoff = 0.25

    public private(set) var isHiddenByUs = false
    private var lastHideTime = -Double.infinity
    private var lastRehideTime = -Double.infinity
    public init() {}

    public func action(wantsHidden: Bool, systemVisible: Bool = false, time: Double) -> Action? {
        guard wantsHidden else { return isHiddenByUs ? .show : nil }
        guard isHiddenByUs else { return .hide }
        guard systemVisible, time - lastHideTime > Self.initialRehideDelay,
              time - lastRehideTime > Self.repeatedRehideBackoff else { return nil }
        return .rehide
    }

    public mutating func complete(_ action: Action, time: Double) {
        switch action {
        case .show:
            isHiddenByUs = false
            lastRehideTime = -.infinity
        case .hide:
            isHiddenByUs = true
            lastHideTime = time
            lastRehideTime = -.infinity
        case .rehide:
            isHiddenByUs = true
            lastHideTime = time
            lastRehideTime = time
        }
    }
}

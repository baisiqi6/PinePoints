import Foundation

extension VisualStyle: Codable {}

public struct NormalizedPoint: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    fileprivate var isInPointerRange: Bool {
        x.isFinite && y.isFinite && (-2.0...2.0).contains(x) && (-2.0...1.0).contains(y)
    }
}

public struct PackJewel: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let color: [Double]

    public init(x: Double, y: Double, color: [Double]) {
        self.x = x
        self.y = y
        self.color = color
    }
}

public struct PackPointer: Codable, Equatable, Sendable {
    public let day: String
    public let night: String?
    public let height: Double
    public let hotspotX: Double
    public let accentCenter: NormalizedPoint
    public let globeCenter: NormalizedPoint?
    public let jewels: [PackJewel]?
    public let miniCompanionUsesDefaultTree: Bool?
}

public struct PackBeams: Codable, Equatable, Sendable {
    public let candle: String?
    public let star: String?
    public let snow: String?
    public let pine: String?
}

public enum SpritePackValidationError: Error, Equatable, Sendable {
    case invalidID
    case reservedID
    case folderIDMismatch(expected: String, actual: String)
    case invalidName
    case invalidAuthor
    case invalidHeight
    case invalidHotspotX
    case invalidAccentCenter
    case invalidGlobeCenter
    case tooManyJewels
    case invalidJewelPosition(index: Int)
    case invalidJewelColor(index: Int)
    case unsafeAssetFilename(String)
}

public struct SpritePackManifest: Codable, Equatable, Sendable {
    public static let builtInTreeID = "pine-tree"
    public let id: String
    public let name: String
    public let author: String
    public let summary: String?
    public let version: String?
    public let license: String?
    public let style: VisualStyle
    public let pointer: PackPointer
    public let beams: PackBeams?

    public func validate(expectedFolderID: String? = nil) throws {
        let bytes = id.utf8
        let hyphen: UInt8 = 45
        guard (1...48).contains(bytes.count), bytes.first != hyphen, bytes.last != hyphen,
              bytes.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == hyphen })
        else { throw SpritePackValidationError.invalidID }
        guard id != Self.builtInTreeID else { throw SpritePackValidationError.reservedID }
        if let expectedFolderID, expectedFolderID != id {
            throw SpritePackValidationError.folderIDMismatch(expected: expectedFolderID, actual: id)
        }

        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 40
        else { throw SpritePackValidationError.invalidName }
        guard !author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, author.count <= 40
        else { throw SpritePackValidationError.invalidAuthor }
        guard pointer.height.isFinite, (16.0...80.0).contains(pointer.height)
        else { throw SpritePackValidationError.invalidHeight }
        guard pointer.hotspotX.isFinite, (0.0...1.0).contains(pointer.hotspotX)
        else { throw SpritePackValidationError.invalidHotspotX }
        guard pointer.accentCenter.isInPointerRange else { throw SpritePackValidationError.invalidAccentCenter }
        if let center = pointer.globeCenter, !center.isInPointerRange {
            throw SpritePackValidationError.invalidGlobeCenter
        }

        if let jewels = pointer.jewels {
            guard jewels.count <= 16 else { throw SpritePackValidationError.tooManyJewels }
            for (index, jewel) in jewels.enumerated() {
                guard NormalizedPoint(x: jewel.x, y: jewel.y).isInPointerRange
                else { throw SpritePackValidationError.invalidJewelPosition(index: index) }
                guard jewel.color.count == 3,
                      jewel.color.allSatisfy({ $0.isFinite && (0.0...1.0).contains($0) })
                else { throw SpritePackValidationError.invalidJewelColor(index: index) }
            }
        }

        for filename in [pointer.day, pointer.night, beams?.candle, beams?.star, beams?.snow, beams?.pine].compactMap({ $0 }) {
            guard Self.isSafeAssetFilename(filename) else { throw SpritePackValidationError.unsafeAssetFilename(filename) }
        }
    }

    public static func isSafeAssetFilename(_ name: String) -> Bool {
        // Check ASCII bytes so combining marks cannot hide a path separator.
        let bytes = name.utf8
        return !name.isEmpty && bytes.suffix(4).elementsEqual(".png".utf8) && bytes.first != 46
            && !bytes.contains(47) && !bytes.contains(92) && !bytes.contains(0)
            && !zip(bytes, bytes.dropFirst()).contains { $0 == 46 && $1 == 46 }
    }
}

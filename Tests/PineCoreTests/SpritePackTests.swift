import Foundation
import Testing
@testable import PineCore

@Test func bundledSnowmanDecodesAndValidates() throws {
    let project = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: project.appendingPathComponent("Themes/ink-snowman/pack.json"))
    let pack = try JSONDecoder().decode(SpritePackManifest.self, from: data)

    try pack.validate(expectedFolderID: "ink-snowman")
    #expect(pack.id == "ink-snowman")
    #expect(pack.name == "钢笔手绘小雪人")
    #expect(pack.author == "@lipingmiao028-lgtm")
    #expect(pack.style == .glass)
    #expect(pack.pointer.day == "snowman_ink.png")
    #expect(pack.pointer.night == nil)
    #expect(pack.pointer.height == 35.8974)
    #expect(pack.pointer.hotspotX == 0.505435)
    #expect(pack.pointer.accentCenter == NormalizedPoint(x: 0, y: -0.066964))
    #expect(pack.pointer.globeCenter == NormalizedPoint(x: 0, y: -0.5))
    #expect(pack.pointer.miniCompanionUsesDefaultTree == true)
    #expect(pack.pointer.jewels == nil)
    #expect(pack.beams == nil)
    #expect(try JSONDecoder().decode(SpritePackManifest.self, from: JSONEncoder().encode(pack)) == pack)
}

@Test(arguments: ["pine-tree", "", "Ink-snowman", "雪人", "ink_snowman", "ink snowman",
                  "-ink", "ink-", String(repeating: "a", count: 49)])
func rejectsInvalidPackIDs(id: String) {
    #expect(throws: SpritePackValidationError.self) { try manifest(id: id).validate() }
}

@Test func rejectsMismatchedFolderID() {
    #expect(throws: SpritePackValidationError.self) {
        try manifest().validate(expectedFolderID: "another-pack")
    }
}

@Test(arguments: ["", " \n ", String(repeating: "雪", count: 41)])
func rejectsInvalidPackNamesAndAuthors(value: String) {
    #expect(throws: SpritePackValidationError.self) { try manifest(name: value).validate() }
    #expect(throws: SpritePackValidationError.self) { try manifest(author: value).validate() }
}

@Test(arguments: ["", "../a.png", "sub/a.png", "sub\\a.png", "/a.png", ".hidden.png",
                  "a..b.png", "a\0.png", "a.jpg", "a.PNG", "a.png.exe"])
func rejectsUnsafeAssetFilenames(filename: String) {
    #expect(!SpritePackManifest.isSafeAssetFilename(filename))
    #expect(throws: SpritePackValidationError.self) { try manifest(day: filename).validate() }
    #expect(throws: SpritePackValidationError.self) { try manifest(night: filename).validate() }
    for beams in [PackBeams(candle: filename, star: nil, snow: nil, pine: nil),
                  PackBeams(candle: nil, star: filename, snow: nil, pine: nil),
                  PackBeams(candle: nil, star: nil, snow: filename, pine: nil),
                  PackBeams(candle: nil, star: nil, snow: nil, pine: filename)] {
        #expect(throws: SpritePackValidationError.self) { try manifest(beams: beams).validate() }
    }
}

@Test(arguments: [15.99, 80.01, Double.infinity, Double.nan])
func rejectsInvalidHeight(height: Double) {
    #expect(throws: SpritePackValidationError.self) { try manifest(height: height).validate() }
}

@Test(arguments: [-0.01, 1.01, -Double.infinity, Double.nan])
func rejectsInvalidHotspot(hotspot: Double) {
    #expect(throws: SpritePackValidationError.self) { try manifest(hotspotX: hotspot).validate() }
}

@Test(arguments: [NormalizedPoint(x: -2.01, y: 0), NormalizedPoint(x: 2.01, y: 0),
                  NormalizedPoint(x: 0, y: -2.01), NormalizedPoint(x: 0, y: 1.01),
                  NormalizedPoint(x: .nan, y: 0), NormalizedPoint(x: 0, y: .infinity)])
func rejectsInvalidCoordinates(point: NormalizedPoint) {
    #expect(throws: SpritePackValidationError.self) { try manifest(accentCenter: point).validate() }
    #expect(throws: SpritePackValidationError.self) { try manifest(globeCenter: point).validate() }
    #expect(throws: SpritePackValidationError.self) {
        try manifest(jewels: [PackJewel(x: point.x, y: point.y, color: [0, 0.5, 1])]).validate()
    }
}

@Test(arguments: [[0.0, 1.0], [0, 0.5, 1, 1], [-0.01, 0, 1], [0, 1.01, 1],
                  [0, 1, Double.nan], [0, Double.infinity, 1]])
func rejectsInvalidJewelColors(color: [Double]) {
    #expect(throws: SpritePackValidationError.self) {
        try manifest(jewels: [PackJewel(x: 0, y: -1, color: color)]).validate()
    }
}

@Test func rejectsMoreThanSixteenJewels() {
    let jewel = PackJewel(x: 0, y: 0, color: [0, 0.5, 1])
    #expect(throws: SpritePackValidationError.self) {
        try manifest(jewels: Array(repeating: jewel, count: 17)).validate()
    }
}

@Test func acceptsManifestBoundariesAndOptionalAssets() throws {
    let jewel = PackJewel(x: -2, y: 1, color: [0, 0.5, 1])
    let id = String(repeating: "a", count: 48)
    try manifest(id: id, name: String(repeating: "雪", count: 40), height: 16, hotspotX: 0,
                 accentCenter: NormalizedPoint(x: 2, y: -2), jewels: Array(repeating: jewel, count: 16))
        .validate(expectedFolderID: id)
    try manifest(id: "z", day: "sprite.day.png", night: "sprite-night.png", height: 80, hotspotX: 1,
                 beams: PackBeams(candle: "candle.png", star: "star.png", snow: "snow.png", pine: "pine.png"))
        .validate(expectedFolderID: "z")
}

private func manifest(id: String = "test-pack", name: String = "Test Pack", author: String = "Test Author",
                      day: String = "day.png", night: String? = nil, height: Double = 42, hotspotX: Double = 0.5,
                      accentCenter: NormalizedPoint = NormalizedPoint(x: 0, y: -0.1),
                      globeCenter: NormalizedPoint? = nil, jewels: [PackJewel]? = nil,
                      beams: PackBeams? = nil) -> SpritePackManifest {
    SpritePackManifest(id: id, name: name, author: author, summary: nil, version: nil, license: nil, style: .pixel,
                       pointer: PackPointer(day: day, night: night, height: height, hotspotX: hotspotX,
                                            accentCenter: accentCenter, globeCenter: globeCenter, jewels: jewels,
                                            miniCompanionUsesDefaultTree: nil),
                       beams: beams)
}

import AppKit
import ImageIO
import OSLog
import PineCore
import UniformTypeIdentifiers

enum SpritePackSource: Int, Equatable {
    case builtIn, community, local
}

struct InstalledSpritePack: Identifiable, Equatable {
    let id: String
    let name: String
    let author: String
    let summary: String
    let source: SpritePackSource
    let manifest: SpritePackManifest?
    let directory: URL?
    let previewImage: NSImage?
    let revision: Date?
    let fileRevisions: [String: Date]

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.author == rhs.author && lhs.summary == rhs.summary
            && lhs.source == rhs.source && lhs.manifest == rhs.manifest && lhs.directory == rhs.directory
            && lhs.revision == rhs.revision && lhs.fileRevisions == rhs.fileRevisions
    }
}

@MainActor
final class SpritePackStore {
    private static let log = Logger(subsystem: "app.pinepoints.macos", category: "sprite-packs")
    private static let manifestByteLimit = 1024 * 1024
    private static let imageByteLimit = 2 * 1024 * 1024
    private let files = FileManager.default

    private var localThemesURL: URL? {
        files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("PinePoints/Themes", isDirectory: true)
    }

    func builtInPack(visualStyle: VisualStyle) -> InstalledSpritePack {
        let name = visualStyle == .pixel ? "pixel_tree_day" : "tree_day"
        let preview = TreeArtRenderer.builtInSpriteURLs(name).lazy.compactMap { NSImage(contentsOf: $0) }.first
        return InstalledSpritePack(id: SpritePackManifest.builtInTreeID, name: "圣诞树",
                                   author: "内置 · 随风格切换", summary: "经典圣诞树指针", source: .builtIn,
                                   manifest: nil, directory: nil, previewImage: preview,
                                   revision: nil, fileRevisions: [:])
    }

    func loadPacks(visualStyle: VisualStyle) -> [InstalledSpritePack] {
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("Themes", isDirectory: true)
        let development = URL(fileURLWithPath: files.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("Themes", isDirectory: true)
        let community = bundled.flatMap { packs(in: $0, source: .community) }
            ?? packs(in: development, source: .community) ?? []
        let local = localThemesURL.flatMap { packs(in: $0, source: .local) } ?? []
        var byID: [String: InstalledSpritePack] = [:]
        for pack in community + local { byID[pack.id] = pack }
        let sorted = byID.values.sorted {
            ($0.source.rawValue, $0.name, $0.id) < ($1.source.rawValue, $1.name, $1.id)
        }
        return [builtInPack(visualStyle: visualStyle)] + sorted
    }

    func openLocalDirectory() {
        guard let url = localThemesURL else {
            Self.log.warning("The user Application Support directory is unavailable")
            return
        }
        do {
            try files.createDirectory(at: url, withIntermediateDirectories: true)
            if !NSWorkspace.shared.open(url) {
                Self.log.warning("Finder could not open the local sprite pack directory")
            }
        } catch {
            Self.log.warning("Could not create the local sprite pack directory: \(String(describing: error), privacy: .public)")
        }
    }

    private func packs(in root: URL, source: SpritePackSource) -> [InstalledSpritePack]? {
        let root = root.resolvingSymlinksInPath().standardizedFileURL
        do {
            let candidates = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                           options: .skipsHiddenFiles)
            return candidates.compactMap { candidate in
                let directory = candidate.resolvingSymlinksInPath().standardizedFileURL
                do {
                    guard Self.isInside(directory, root) else {
                        throw PackFileError.outsideDirectory(candidate.lastPathComponent)
                    }
                    guard files.fileExists(atPath: directory.appendingPathComponent("pack.json").path) else { return nil }
                    return try loadPack(in: directory, folderID: candidate.lastPathComponent, source: source)
                } catch {
                    Self.log.warning("Skipping sprite pack \(candidate.lastPathComponent, privacy: .public): \(String(describing: error), privacy: .public)")
                    return nil
                }
            }
        } catch let error as NSError where error.domain == NSCocoaErrorDomain
            && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError) {
            return nil
        } catch {
            Self.log.warning("Could not scan sprite pack directory: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private func loadPack(in directory: URL, folderID: String, source: SpritePackSource) throws -> InstalledSpritePack {
        let (data, revision) = try Self.readFile("pack.json", in: directory, limit: Self.manifestByteLimit)
        let manifest = try JSONDecoder().decode(SpritePackManifest.self, from: data)
        try manifest.validate(expectedFolderID: folderID)

        let day = try Self.readPNG(manifest.pointer.day, in: directory)
        // Track each timestamp so changing a file older than the newest asset still triggers a reload.
        var revisions: [String: Date] = [:]
        revisions["pack.json"] = revision
        revisions[manifest.pointer.day] = day.revision
        let optionalFiles = [manifest.pointer.night, manifest.beams?.candle, manifest.beams?.star,
                             manifest.beams?.snow, manifest.beams?.pine].compactMap { $0 }
        for filename in Set(optionalFiles) where filename != manifest.pointer.day {
            revisions[filename] = try Self.readPNG(filename, in: directory).revision
        }

        return InstalledSpritePack(id: manifest.id, name: manifest.name, author: manifest.author,
                                   summary: manifest.summary ?? "", source: source, manifest: manifest,
                                   directory: directory, previewImage: NSImage(cgImage: day.image, size: .zero),
                                   revision: revisions.values.max(), fileRevisions: revisions)
    }

    static func readPNG(_ filename: String, in directory: URL) throws -> (image: CGImage, revision: Date?) {
        guard SpritePackManifest.isSafeAssetFilename(filename) else { throw PackFileError.invalidPNG(filename) }
        let (data, revision) = try readFile(filename, in: directory, limit: imageByteLimit)
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...512).contains(width),
              let height = properties[kCGImagePropertyPixelHeight] as? Int, (1...512).contains(height),
              let image = CGImageSourceCreateImageAtIndex(source, 0, options),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              image.width == width, image.height == height
        else { throw PackFileError.invalidPNG(filename) }
        return (image, revision)
    }

    private static func readFile(_ filename: String, in directory: URL, limit: Int) throws -> (Data, Date?) {
        let url = directory.appendingPathComponent(filename).resolvingSymlinksInPath().standardizedFileURL
        guard isInside(url, directory) else { throw PackFileError.outsideDirectory(filename) }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
        guard values.isRegularFile == true else { throw PackFileError.notRegularFile(filename) }
        guard let size = values.fileSize, (1...limit).contains(size) else { throw PackFileError.invalidFileSize(filename) }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: limit + 1), (1...limit).contains(data.count)
        else { throw PackFileError.invalidFileSize(filename) }
        return (data, values.contentModificationDate)
    }

    private static func isInside(_ url: URL, _ directory: URL) -> Bool {
        let parent = directory.pathComponents
        let child = url.pathComponents
        return child.count > parent.count && child.starts(with: parent)
    }

    private enum PackFileError: Error {
        case outsideDirectory(String)
        case notRegularFile(String)
        case invalidFileSize(String)
        case invalidPNG(String)
    }
}

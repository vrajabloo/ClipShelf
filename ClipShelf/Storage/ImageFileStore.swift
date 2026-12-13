import Foundation

/// Image payloads live as files next to the database; rows reference them by
/// file name. Each image can have a thumbnail, kept in a sibling folder and
/// removed together with its image.
struct ImageFileStore {
    let vault: Vault?
    let directory: URL
    let thumbnailDirectory: URL

    init(directory: URL, thumbnailDirectory: URL, vault: Vault? = nil) throws {
        self.vault = vault
        self.directory = directory
        self.thumbnailDirectory = thumbnailDirectory
        for folder in [directory, thumbnailDirectory] {
            try FileManager.default.createDirectory(
                at: folder,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
    }

    /// Writes `data` to a new file and returns its name.
    func write(_ data: Data, fileExtension: String) throws -> String {
        let name = UUID().uuidString + "." + fileExtension
        try (vault?.seal(data) ?? data).write(to: url(for: name), options: .atomic)
        return name
    }

    func url(for name: String) -> URL {
        directory.appendingPathComponent(name, isDirectory: false)
    }

    func thumbnailURL(for name: String) -> URL {
        thumbnailDirectory.appendingPathComponent(name + ".thumbnail", isDirectory: false)
    }

    func data(for name: String) throws -> Data {
        let data = try Data(contentsOf: url(for: name), options: .mappedIfSafe)
        return try vault?.open(data) ?? data
    }

    /// Removes the named images and their thumbnails.
    func remove(_ names: [String]) {
        for name in names {
            Self.removeFile(at: url(for: name))
            Self.removeFile(at: thumbnailURL(for: name))
        }
    }

    func allFileNames() -> Set<String> {
        Self.fileNames(in: directory)
    }

    /// Image names that have a thumbnail on disk.
    func allThumbnailedNames() -> Set<String> {
        Set(Self.fileNames(in: thumbnailDirectory).map { name in
            name.hasSuffix(".thumbnail") ? String(name.dropLast(".thumbnail".count)) : name
        })
    }

    private static func fileNames(in folder: URL) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.filter { !$0.hasPrefix(".") })
    }

    private static func removeFile(at url: URL) {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            return
        } catch {
            Log.storage.error("Could not remove a file: \(error.localizedDescription, privacy: .public)")
        }
    }
}

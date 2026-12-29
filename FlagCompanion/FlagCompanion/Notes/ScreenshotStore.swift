import ChallengeLibrary
import Foundation
import ImageIO
import LogStore
import UniformTypeIdentifiers

nonisolated struct ScreenshotStore: Sendable {
    let folder: URL
    let budget: StorageBudget?

    private func directory(create: Bool = true) throws -> URL {
        let url = folder.appending(path: "prints", directoryHint: .isDirectory)
        if create && !FileManager.default.fileExists(atPath: url.path) {
            try ProtectedFiles.createFolder(at: url)
        }
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileReadNoPermission)
        }
        return url
    }

    func files() throws -> [URL] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory(),
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey],
            options: .skipsHiddenFiles)
        return urls.filter { url in
            guard
                let values = try? url.resourceValues(forKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey,
                ])
            else { return false }
            return values.isRegularFile == true && values.isSymbolicLink != true
                && values.contentType?.conforms(to: .image) == true
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Consume the provider while its temporary file is still available.
    func receive(
        _ provider: NSItemProvider, completion: @escaping @Sendable (Result<URL, Error>) -> Void
    ) {
        let file = provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        let image = provider.registeredTypeIdentifiers.first {
            UTType($0)?.conforms(to: .image) == true
        }
        guard let type = file ? UTType.fileURL.identifier : image else {
            completion(.failure(CocoaError(.fileReadUnsupportedScheme)))
            return
        }
        provider.loadDataRepresentation(forTypeIdentifier: type) { data, error in
            completion(
                Result {
                    guard let data else { throw error ?? CocoaError(.fileReadUnknown) }
                    guard file else { return try save(data) }
                    guard let url = URL(dataRepresentation: data, relativeTo: nil)
                    else { throw CocoaError(.fileReadUnknown) }
                    return try importFile(url)
                })
        }
    }

    func importFile(_ url: URL) throws -> URL {
        guard url.isFileURL,
            try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw CocoaError(.fileReadUnknown) }
        return try save(Data(contentsOf: url, options: .mappedIfSafe))
    }

    func save(_ data: Data) throws -> URL {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let type = CGImageSourceGetType(source),
            let format = UTType(type as String), format.conforms(to: .image),
            let ext = format.preferredFilenameExtension,
            Self.thumbnail(source, size: 64) != nil
        else { throw CocoaError(.fileReadCorruptFile) }
        let stamp = Date.now.ISO8601Format().replacingOccurrences(of: ":", with: "-")
        let url = try directory().appending(path: "\(stamp)-\(UUID().uuidString.prefix(8)).\(ext)")
        let write = { try ProtectedFiles.write(data, to: url) }
        if let budget {
            try budget.storeScreenshot(bytes: data.count, save: write)
        } else {
            try write()
        }
        return url
    }

    /// Markdown is untrusted. Resolve a single filename inside this challenge,
    /// never a remote image or a path outside its gallery.
    func previewURL(for destination: URL) -> URL? {
        let path = destination.relativeString
        guard let prefix = ["prints/", "../prints/"].first(where: { path.hasPrefix($0) }),
            let name = path.dropFirst(prefix.count).removingPercentEncoding,
            !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\0"),
            let root = try? directory(create: false)
        else { return nil }
        let url = root.appending(component: name, directoryHint: .notDirectory)
        guard
            let values = try? url.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey,
            ]), values.isRegularFile == true, values.isSymbolicLink != true,
            values.contentType?.conforms(to: .image) == true
        else { return nil }
        return url
    }

    static func thumbnail(at url: URL, size: Int = 480) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return thumbnail(source, size: size)
    }

    private static func thumbnail(_ source: CGImageSource, size: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Generated names use filesystem-safe UTC timestamps. Keep imported
    /// filenames visible if they don't use our naming convention.
    static func captureDate(_ url: URL) -> Date? {
        let name = url.deletingPathExtension().lastPathComponent
        let parts = name.split(separator: "T", maxSplits: 1)
        guard parts.count == 2, parts[1].dropFirst(8).hasPrefix("Z-") else { return nil }
        let time = parts[1].prefix(8).replacingOccurrences(of: "-", with: ":")
        return try? Date("\(parts[0])T\(time)Z", strategy: .iso8601)
    }

    static func markdown(_ url: URL, fromNotes: Bool = false) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let name = url.lastPathComponent.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return "![](\(fromNotes ? "../" : "")prints/\(name))"
    }
}

#if os(iOS) || os(macOS)
import CryptoKit
import Foundation
#if os(iOS)
import GemmaRuntime
#endif

// One device-wide model, never a journal, key or download token. The actor
// serializes imports, inference and removal away from the main thread.
actor Gemma {
    static let shared = Gemma()
    static let bytes = 304_005_120
    static let digest = "757e9119fa5bd667a2774fb470ac4afcd3190a21c677f8e69a5d6bc908abdd63"
    static let filename = "gemma3-270m-it-q8.litertlm"
    private let directory: URL
    private var model: URL { directory.appendingPathComponent(Self.filename) }
    enum Failure: Error { case wrongFile }

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("Gemma", isDirectory: true)) {
        self.directory = directory
    }

    var installed: Bool { FileManager.default.fileExists(atPath: model.path) }

    static func verify(_ url: URL, bytes: Int = Gemma.bytes, digest: String = Gemma.digest) throws {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == bytes else { throw Failure.wrongFile }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == digest else { throw Failure.wrongFile }
    }

    func install(_ source: URL) throws {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let info = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, info.fileSize == Self.bytes else { throw Failure.wrongFile }
        let fm = FileManager.default
        var folder = directory
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
        let staged = directory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: staged) }
        try fm.copyItem(at: source, to: staged)
        try Self.verify(staged)
        try Task.checkCancellation()
        try fm.moveItem(at: staged, to: model)
    }

    func remove() throws {
        if installed { try FileManager.default.removeItem(at: model) }
    }

    #if os(iOS)
    func respond(_ input: String) throws -> String {
        try Task.checkCancellation()
        return try GemmaRuntime.respond(model: model, prompt: """
        Join these facts into one short English sentence. Keep the mode, exact times in order and comparison as written. Only return the sentence. No advice.
        \(input)
        """)
    }
    #endif
}
#endif

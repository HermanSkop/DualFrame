import Foundation

/// Manages temporary and persisted media files, descriptive filenames, and manifest persistence.
///
/// File naming convention:
/// - `IMG_YYYYMMDD_HHMMSS_LANDSCAPE.jpg`
/// - `IMG_YYYYMMDD_HHMMSS_PORTRAIT.jpg`
/// - `VID_YYYYMMDD_HHMMSS_LANDSCAPE.mp4`
/// - `VID_YYYYMMDD_HHMMSS_PORTRAIT.mp4`
public final class StorageService: Sendable {
    private let baseDirectoryURL: URL
    private let temporaryRecordingsURL: URL
    private let capturesDirectoryURL: URL
    private let manifestURL: URL

    public init(customRootDirectory: URL? = nil) {
        let fileManager = FileManager.default
        if let customRootDirectory {
            self.baseDirectoryURL = customRootDirectory
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.baseDirectoryURL = appSupport.appendingPathComponent("DualFrame", isDirectory: true)
        }

        self.temporaryRecordingsURL = fileManager.temporaryDirectory.appendingPathComponent("DualFrameRaw", isDirectory: true)
        self.capturesDirectoryURL = baseDirectoryURL.appendingPathComponent("Captures", isDirectory: true)
        self.manifestURL = baseDirectoryURL.appendingPathComponent("captures_manifest.json", isDirectory: false)

        try? fileManager.createDirectory(at: baseDirectoryURL, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: temporaryRecordingsURL, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: capturesDirectoryURL, withIntermediateDirectories: true)
    }

    // MARK: - Timestamp & Filename Formatting

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter
    }()

    /// Generates a deterministic timestamp token (`YYYYMMDD_HHMMSS`) for a capture date.
    public func makeTimestampToken(for date: Date = Date()) -> String {
        Self.timestampFormatter.string(from: date)
    }

    /// Generates descriptive filename matching the required specification:
    /// `IMG_20261130_120000_LANDSCAPE.jpg` or `VID_20261130_120000_PORTRAIT.mp4`.
    public func makeFilename(
        kind: MediaKind,
        timestampToken: String,
        aspectRatio: DualAspectRatio
    ) -> String {
        let prefix = (kind == .photo) ? "IMG" : "VID"
        let ext = (kind == .photo) ? "jpg" : "mp4"
        return "\(prefix)_\(timestampToken)_\(aspectRatio.filenameSuffix).\(ext)"
    }

    // MARK: - File URLs & Persistence

    /// Allocates a temporary file URL for an active raw video recording.
    public func makeTemporaryRawRecordingURL(timestampToken: String) -> URL {
        temporaryRecordingsURL.appendingPathComponent("RAW_\(timestampToken)_\(UUID().uuidString.prefix(6)).mov")
    }

    /// Resolves the full file URL for a relative path inside the captures folder.
    public func fileURL(forRelativePath relativePath: String) -> URL {
        capturesDirectoryURL.appendingPathComponent(relativePath, isDirectory: false)
    }

    /// Writes processed JPEG data to the local captures directory and returns the relative path and file URL.
    public func writePhotoData(_ data: Data, filename: String) throws -> (relativePath: String, fileURL: URL) {
        let destination = capturesDirectoryURL.appendingPathComponent(filename, isDirectory: false)
        do {
            try data.write(to: destination, options: [.atomic])
            return (filename, destination)
        } catch {
            throw DualFrameError.fileSystemError(error.localizedDescription)
        }
    }

    /// Allocates a destination URL inside the captures directory for a processed video output.
    public func prepareVideoOutputURL(filename: String) -> (relativePath: String, fileURL: URL) {
        let destination = capturesDirectoryURL.appendingPathComponent(filename, isDirectory: false)
        return (filename, destination)
    }

    /// Removes a temporary raw source recording file after dual processing completes.
    public func removeTemporaryFile(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Cleans all orphaned raw recording files in the temporary directory.
    public func cleanupOrphanedTemporaryRecordings() {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: temporaryRecordingsURL,
            includingPropertiesForKeys: nil
        ) else { return }
        for url in items {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Manifest Persistence

    public func loadManifest() -> [CapturedMediaGroup] {
        guard FileManager.default.fileExists(atPath: manifestURL.path),
              let data = try? Data(contentsOf: manifestURL) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([CapturedMediaGroup].self, from: data)) ?? []
    }

    public func saveManifest(_ groups: [CapturedMediaGroup]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(groups)
        try data.write(to: manifestURL, options: [.atomic])
    }
}

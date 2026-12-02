// Author: JunyoungJung · 2026-12-02
import Foundation

public enum BriefingStoreError: Error, Sendable, Equatable {
    /// The day file exists but is not a day record this app can read. It is left exactly
    /// as it is: nothing is appended to it and nothing replaces it.
    case corrupt(day: LocalDay, detail: String)
    /// The record holds a value that cannot be written, such as a malformed `ItemRef`.
    /// Nothing was written.
    case invalidRecord(detail: String)
    /// The file system refused a read, write or delete.
    case fileSystem(path: String, detail: String)
}

/// The briefing history: one JSON file per day, `<directory>/<YYYY-MM-DD>.json`.
///
/// Files are private to the user (0600, directory 0700) and excluded from backup, because
/// they hold summaries of company messages. A write goes to a temporary file first and
/// replaces the day file in one rename, so a crash never leaves half a file.
///
/// A window reads only the day it shows, so nothing here loads every file.
public actor BriefingStore {
    public let directory: URL
    private let timeZone: TimeZone
    private let fileManager = FileManager.default

    /// `~/Library/Application Support/ToDooray/briefings`.
    public static var standardDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "ToDooray").appending(path: "briefings")
    }

    /// `timeZone` decides which day file a briefing or action belongs to.
    public init(directory: URL, timeZone: TimeZone = .autoupdatingCurrent) {
        self.directory = directory
        self.timeZone = timeZone
    }

    /// The day's record, or an empty one when the day has no file.
    public func record(for day: LocalDay) throws(BriefingStoreError) -> DayRecord {
        let file = fileURL(for: day)
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return DayRecord(day: day)
        } catch {
            throw .fileSystem(path: file.path, detail: error.localizedDescription)
        }

        let record: DayRecord
        do {
            record = try Self.decoder.decode(DayRecord.self, from: data)
        } catch {
            throw .corrupt(day: day, detail: String(describing: error))
        }
        guard record.day == day else {
            throw .corrupt(day: day, detail: "The file says it holds \(record.day)")
        }
        return record
    }

    /// Adds the briefing to the file of the day it was created.
    public func append(_ briefing: Briefing) throws(BriefingStoreError) {
        var record = try record(for: LocalDay(containing: briefing.createdAt, in: timeZone))
        record.briefings.append(briefing)
        try write(record)
    }

    /// Adds the action to the file of the day it happened.
    public func append(_ action: UserAction) throws(BriefingStoreError) {
        var record = try record(for: LocalDay(containing: action.at, in: timeZone))
        record.actions.append(action)
        try write(record)
    }

    /// Every day that has a file, oldest first. Only file names are read.
    public func availableDays() throws(BriefingStoreError) -> [LocalDay] {
        try fileNames().compactMap(Self.day(inFileName:)).sorted()
    }

    /// Deletes every day file older than `retention` allows, corrupt ones included.
    /// Returns the deleted days, oldest first.
    @discardableResult
    public func prune(keeping retention: Retention, today: LocalDay) throws(BriefingStoreError) -> [LocalDay] {
        let oldestKept = retention.oldestKept(today: today)
        var deleted: [LocalDay] = []
        for name in try fileNames() {
            let dayOfFile = Self.day(inFileName: name)
            // A temporary file left by a crash holds that day's data too.
            guard let day = dayOfFile ?? Self.day(inTemporaryName: name), day < oldestKept else { continue }
            let file = directory.appending(path: name)
            do {
                try fileManager.removeItem(at: file)
            } catch {
                throw .fileSystem(path: file.path, detail: error.localizedDescription)
            }
            if dayOfFile != nil { deleted.append(day) }
        }
        return deleted.sorted()
    }

    /// Every item reported as a todo on `day`.
    public func reportedRefs(on day: LocalDay) throws(BriefingStoreError) -> Set<ItemRef> {
        try record(for: day).reportedRefs
    }

    // MARK: - Files

    private func fileURL(for day: LocalDay) -> URL {
        directory.appending(path: "\(day).json")
    }

    /// `2026-12-02.json` and nothing else.
    private static func day(inFileName name: String) -> LocalDay? {
        guard name.hasSuffix(".json") else { return nil }
        return LocalDay(String(name.dropLast(".json".count)))
    }

    /// `.2026-12-02.json.<UUID>.tmp`, the name `write` uses before its rename.
    private static func day(inTemporaryName name: String) -> LocalDay? {
        guard name.hasPrefix("."), name.hasSuffix(".tmp") else { return nil }
        return day(inFileName: String(name.dropFirst().prefix("YYYY-MM-DD.json".count)))
    }

    /// File names in the directory. None when the directory does not exist yet.
    private func fileNames() throws(BriefingStoreError) -> [String] {
        do {
            return try fileManager.contentsOfDirectory(atPath: directory.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        } catch {
            throw .fileSystem(path: directory.path, detail: error.localizedDescription)
        }
    }

    private func write(_ record: DayRecord) throws(BriefingStoreError) {
        let data: Data
        do {
            data = try Self.encoder.encode(record)
        } catch {
            throw .invalidRecord(detail: String(describing: error))
        }

        let file = fileURL(for: record.day)
        let temporary = directory.appending(path: ".\(record.day).json.\(UUID().uuidString).tmp")
        do {
            try preparePrivateDirectory()
            try writePrivately(data, to: temporary)
            try excludeFromBackup(temporary)
            // rename(2) replaces the day file in one step.
            guard rename(temporary.path, file.path) == 0 else { throw lastPOSIXError() }
        } catch {
            try? fileManager.removeItem(at: temporary)
            throw .fileSystem(path: file.path, detail: error.localizedDescription)
        }
    }

    private func preparePrivateDirectory() throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try excludeFromBackup(directory)
    }

    /// Creates the file with 0600 from the start, so no other user can ever open it.
    private func writePrivately(_ data: Data, to file: URL) throws {
        let descriptor = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw lastPOSIXError() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        // open(2) applies the umask, which may only remove bits. Set the mode exactly.
        guard fchmod(descriptor, 0o600) == 0 else { throw lastPOSIXError() }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
    }

    private func lastPOSIXError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    private func excludeFromBackup(_ url: URL) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = url
        try url.setResourceValues(values)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

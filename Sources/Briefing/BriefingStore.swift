// Author: JunyoungJung · 2026-12-02
import Foundation

public enum BriefingStoreError: Error, Sendable, Equatable {
    /// 날짜 파일이 있지만 이 앱이 읽을 수 있는 날짜 기록이 아니다. 파일은 그대로 두어,
    /// 덧붙이지도 바꾸지도 않는다.
    case corrupt(day: LocalDay, detail: String)
    /// 기록에 쓸 수 없는 값이 있다. 예를 들어 형식이 잘못된 `ItemRef`다.
    /// 아무것도 쓰지 않았다.
    case invalidRecord(detail: String)
    /// 파일 시스템이 읽기, 쓰기, 삭제를 거부했다.
    case fileSystem(path: String, detail: String)
}

/// 브리핑 기록. 날짜마다 JSON 파일 하나, `<directory>/<YYYY-MM-DD>.json`에 둔다.
///
/// 회사 메시지의 요약이 들어 있으므로 파일은 사용자만 열 수 있게 하고(파일 0600, 폴더 0700)
/// 백업에서 뺀다. 쓰기는 먼저 임시 파일에 쓴 뒤 rename 한 번으로 날짜 파일을 바꾸므로, 중간에
/// 죽어도 반쪽짜리 파일이 남지 않는다.
///
/// 창은 보여 주는 날짜만 읽으므로, 여기에는 모든 파일을 읽는 기능이 없다.
public actor BriefingStore {
    public let directory: URL
    private let timeZone: TimeZone
    private let fileManager = FileManager.default

    /// `~/Library/Application Support/ToDooray/briefings`.
    public static var standardDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "ToDooray").appending(path: "briefings")
    }

    /// `timeZone`이 브리핑이나 행동이 어느 날짜 파일에 들어갈지 정한다.
    public init(directory: URL, timeZone: TimeZone = .autoupdatingCurrent) {
        self.directory = directory
        self.timeZone = timeZone
    }

    /// 그 날짜의 기록. 파일이 없는 날짜면 빈 기록.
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

    /// 브리핑을 만든 날짜의 파일에 덧붙인다.
    public func append(_ briefing: Briefing) throws(BriefingStoreError) {
        var record = try record(for: LocalDay(containing: briefing.createdAt, in: timeZone))
        record.briefings.append(briefing)
        try write(record)
    }

    /// 행동을 한 날짜의 파일에 덧붙인다.
    public func append(_ action: UserAction) throws(BriefingStoreError) {
        var record = try record(for: LocalDay(containing: action.at, in: timeZone))
        record.actions.append(action)
        try write(record)
    }

    /// 파일이 있는 모든 날짜, 오래된 순. 파일 이름만 읽는다.
    public func availableDays() throws(BriefingStoreError) -> [LocalDay] {
        try fileNames().compactMap(Self.day(inFileName:)).sorted()
    }

    /// `retention`이 허용하는 것보다 오래된 날짜 파일을 손상된 파일까지 모두 지운다.
    /// 지운 날짜를 오래된 순으로 돌려준다.
    @discardableResult
    public func prune(keeping retention: Retention, today: LocalDay) throws(BriefingStoreError) -> [LocalDay] {
        let oldestKept = retention.oldestKept(today: today)
        var deleted: [LocalDay] = []
        for name in try fileNames() {
            let dayOfFile = Self.day(inFileName: name)
            // 중간에 죽어서 남은 임시 파일에도 그날의 데이터가 들어 있다.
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

    /// `day`에 할 일로 알린 모든 항목.
    public func reportedRefs(on day: LocalDay) throws(BriefingStoreError) -> Set<ItemRef> {
        try record(for: day).reportedRefs
    }

    // MARK: - 파일

    private func fileURL(for day: LocalDay) -> URL {
        directory.appending(path: "\(day).json")
    }

    /// `2026-12-02.json` 모양의 이름만.
    private static func day(inFileName name: String) -> LocalDay? {
        guard name.hasSuffix(".json") else { return nil }
        return LocalDay(String(name.dropLast(".json".count)))
    }

    /// `.2026-12-02.json.<UUID>.tmp`. `write`가 rename 전에 쓰는 이름.
    private static func day(inTemporaryName name: String) -> LocalDay? {
        guard name.hasPrefix("."), name.hasSuffix(".tmp") else { return nil }
        return day(inFileName: String(name.dropFirst().prefix("YYYY-MM-DD.json".count)))
    }

    /// 폴더 안의 파일 이름. 폴더가 아직 없으면 비어 있다.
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
            // rename(2)는 날짜 파일을 한 번에 바꾼다.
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

    /// 처음부터 0600으로 파일을 만들어, 다른 사용자가 열 수 있는 순간이 없게 한다.
    private func writePrivately(_ data: Data, to file: URL) throws {
        let descriptor = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw lastPOSIXError() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        // open(2)는 umask를 적용하므로 권한 비트가 빠질 수 있다. 모드를 정확히 다시 정한다.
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

// Author: JunyoungJung · 2026-12-02
import Foundation

/// 실시간 감시가 어디까지 처리했는지. 앱이 따로 저장하는 감시 상태는 이것뿐이다.
///
/// "처리했다"는 그 범위의 새 요청을 브리핑했거나, 규칙에 걸린 것이 없어 브리핑할 것이 없었다는
/// 뜻이다. 대기 중인 요청은 저장하지 않는다. 앱을 다시 켜면 이 커서부터 다시 읽어 같은 요청을
/// 다시 찾고, 이미 알린 것은 그날의 기록(`DayRecord.reportedRefs`)으로 뺀다. 오늘 전체 브리핑이
/// 성공하면 그 실행이 읽은 범위까지 옮겨, 바로 뒤의 실시간 확인이 같은 항목을 다시 읽지 않게 한다.
public struct BriefingCursor: Hashable, Sendable {
    /// 방마다 끝까지 읽은 시각. 키는 방 ID이고, 여기 있는 방이 본 적 있는 방이다.
    public var rooms: [String: Date]
    /// 메신저를 빠짐없이 확인한 마지막 시각. 처음 보는 방은 이 시각부터 읽는다. nil이면 아직
    /// 한 번도 확인하지 않은 것이고, 다음 확인은 모든 방의 기준 시각만 잡는다.
    public var chatCheckedAt: Date?
    /// 바뀐 업무를 이 시각부터 읽는다. nil이면 다음 확인이 기준 시각만 잡는다.
    public var taskCheckedAt: Date?
    /// 브리핑(실시간이나 전체)이 Slack을 끝까지 읽은 마지막 실행의 시각.
    public var slackCheckedAt: Date?
    /// 이 시각 뒤에 받은 메일을 읽는다. nil이면 다음 확인이 기준 시각만 잡는다.
    public var mailCheckedAt: Date?

    public init(rooms: [String: Date] = [:], chatCheckedAt: Date? = nil, taskCheckedAt: Date? = nil, slackCheckedAt: Date? = nil, mailCheckedAt: Date? = nil) {
        self.rooms = rooms
        self.chatCheckedAt = chatCheckedAt
        self.taskCheckedAt = taskCheckedAt
        self.slackCheckedAt = slackCheckedAt
        self.mailCheckedAt = mailCheckedAt
    }

    /// 열린 방은 확인할 때마다 시각이 새로 적힌다. 이만큼 오래 적히지 않은 방은 보관됐거나 나간
    /// 방이므로 저장할 때 뺀다.
    static let forgottenRoomAge: TimeInterval = 14 * 24 * 60 * 60

    /// 두 범위 중 더 멀리 읽은 쪽. 전체 브리핑이 읽은 범위를 실시간 감시의 커서에 더할 때 쓴다.
    func merging(_ other: BriefingCursor) -> BriefingCursor {
        func later(_ left: Date?, _ right: Date?) -> Date? {
            guard let left else { return right }
            guard let right else { return left }
            return max(left, right)
        }
        return BriefingCursor(
            rooms: rooms.merging(other.rooms) { max($0, $1) },
            chatCheckedAt: later(chatCheckedAt, other.chatCheckedAt),
            taskCheckedAt: later(taskCheckedAt, other.taskCheckedAt),
            slackCheckedAt: later(slackCheckedAt, other.slackCheckedAt),
            mailCheckedAt: later(mailCheckedAt, other.mailCheckedAt)
        )
    }

    func forgettingOldRooms(now: Date) -> BriefingCursor {
        var copy = self
        copy.rooms = rooms.filter { now.timeIntervalSince($0.value) < Self.forgottenRoomAge }
        return copy
    }
}

extension BriefingCursor: Codable {
    private enum CodingKeys: String, CodingKey {
        case version, rooms, chatCheckedAt, taskCheckedAt, slackCheckedAt, mailCheckedAt
    }

    /// 예전 앱이 파일을 잘못 읽을 수 있을 때만 올린다.
    static let formatVersion = 1

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .version)
        guard version == Self.formatVersion else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: container, debugDescription: "Unknown cursor version \(version)")
        }
        rooms = try container.decode([String: Date].self, forKey: .rooms)
        chatCheckedAt = try container.decodeIfPresent(Date.self, forKey: .chatCheckedAt)
        taskCheckedAt = try container.decodeIfPresent(Date.self, forKey: .taskCheckedAt)
        slackCheckedAt = try container.decodeIfPresent(Date.self, forKey: .slackCheckedAt)
        mailCheckedAt = try container.decodeIfPresent(Date.self, forKey: .mailCheckedAt)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.formatVersion, forKey: .version)
        try container.encode(rooms, forKey: .rooms)
        try container.encodeIfPresent(chatCheckedAt, forKey: .chatCheckedAt)
        try container.encodeIfPresent(taskCheckedAt, forKey: .taskCheckedAt)
        try container.encodeIfPresent(slackCheckedAt, forKey: .slackCheckedAt)
        try container.encodeIfPresent(mailCheckedAt, forKey: .mailCheckedAt)
    }
}

/// 커서 파일. 브리핑 기록과 같은 폴더의 `realtime-cursor.json`이다. 날짜 파일 이름이 아니므로
/// `BriefingStore`의 날짜 목록과 보관 기간 정리에는 걸리지 않는다.
///
/// 방 ID와 시각만 담지만 기록과 같이 사용자만 열 수 있게(파일 0600, 폴더 0700) 쓰고 백업에서 뺀다.
public struct BriefingCursorFile: Sendable {
    public static let fileName = "realtime-cursor.json"

    public let url: URL

    public init(directory: URL) {
        url = directory.appending(path: Self.fileName)
    }

    /// 파일이 없거나 읽을 수 없으면 빈 커서. 빈 커서는 다음 확인에서 기준 시각만 잡으므로 지난
    /// 대화로 알리지 않는다.
    public func load() -> BriefingCursor {
        guard let data = try? Data(contentsOf: url) else { return BriefingCursor() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(BriefingCursor.self, from: data)) ?? BriefingCursor()
    }

    /// 임시 파일에 쓴 뒤 rename 한 번으로 바꾼다.
    public func save(_ cursor: BriefingCursor) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(cursor)

        let fileManager = FileManager.default
        let directory = url.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = directory.appending(path: ".\(Self.fileName).\(UUID().uuidString).tmp")
        defer { try? fileManager.removeItem(at: temporary) }
        // 처음부터 0600으로 만들어, 다른 사용자가 열 수 있는 순간이 없게 한다. open(2)는 umask를
        // 적용하므로 모드를 다시 정한다.
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard fchmod(descriptor, 0o600) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try handle.write(contentsOf: data)
        try handle.close()
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var backupExcluded = temporary
        try backupExcluded.setResourceValues(values)
        guard rename(temporary.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

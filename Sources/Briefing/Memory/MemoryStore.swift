// Author: JunyoungJung · 2026-12-02
import Foundation

/// 메모리 파일. 브리핑 기록과 같은 폴더의 `memory.json`이다. 날짜 파일 이름이 아니므로 `BriefingStore`의
/// 날짜 목록과 보관 기간 정리에는 걸리지 않는다.
///
/// 동료의 이름과 소속이 들어 있으므로 기록과 같이 사용자만 열 수 있게(파일 0600, 폴더 0700) 쓰고 백업에서
/// 뺀다. 고칠 때마다 읽고, 고치고, 임시 파일에 쓴 뒤 rename 한 번으로 바꾼다. 실패한 동작은 파일을 바꾸지
/// 않는다. 파일이 깨졌거나 심볼릭 링크면 읽지도 덮어쓰지도 않는다.
///
/// 앱 파일이 아직 없으면 기존 브리핑의 `briefing-memory.json`을 한 번 가져와 앱 파일로 쓴다(정한 것 2).
/// 그 뒤로는 기존 파일을 읽지 않는다.
public actor MemoryStore {
    public static let fileName = "memory.json"

    public let url: URL
    /// 기존 브리핑의 메모리 파일. 가져오지 않으면 nil.
    public let legacyURL: URL?
    private let timeZone: TimeZone

    /// `timeZone`이 항목에 적는 날짜를 정한다.
    public init(directory: URL, legacy: URL? = nil, timeZone: TimeZone = .autoupdatingCurrent) {
        url = directory.appending(path: Self.fileName)
        legacyURL = legacy
        self.timeZone = timeZone
    }

    /// 지금 메모리. 파일이 없으면 기존 메모리를 가져오고, 그것도 없으면 빈 메모리.
    public func load() throws(MemoryError) -> Memory {
        if let memory = try read() { return memory }
        guard let imported = importLegacy() else { return Memory() }
        // 가져온 것을 바로 앱 파일로 써서, 다음부터는 기존 파일을 다시 읽지 않는다.
        try? write(imported)
        return imported
    }

    /// 읽고, `change`로 고치고, 저장한다. `change`가 던지면 저장하지 않는다.
    @discardableResult
    public func update<Value: Sendable>(_ change: @Sendable (inout Memory) throws(MemoryError) -> Value) throws(MemoryError) -> Value {
        var memory = try load()
        let value = try change(&memory)
        try write(memory)
        return value
    }

    /// 사용자가 고친다. `change`는 오늘 날짜를 받아 직접 입력 항목에 적는다.
    @discardableResult
    public func edit<Value: Sendable>(now: Date = Date(), _ change: @Sendable (inout Memory, LocalDay) throws(MemoryError) -> Value) throws(MemoryError) -> Value {
        let today = LocalDay(containing: now, in: timeZone)
        return try update { memory throws(MemoryError) in try change(&memory, today) }
    }

    /// 브리핑의 제안을 `now`에 보탠다. 규칙에 맞지 않으면 아무것도 바꾸지 않고 이유를 던진다.
    public func learn(_ proposal: MemoryProposal, myName: String?, now: Date) throws(MemoryError) -> LearnResult {
        let zone = timeZone
        return try update { memory throws(MemoryError) in
            let (learned, result) = try memory.learning(proposal, myName: myName, now: now, timeZone: zone)
            memory = learned
            return result
        }
    }

    /// 통째로 바꾼다. 디버그 콘솔이 쓴다. 규칙에 맞지 않으면 쓰지 않는다.
    public func replace(with memory: Memory) throws(MemoryError) {
        try write(try memory.validated())
    }

    // MARK: - 파일

    private func read() throws(MemoryError) -> Memory? {
        if Self.isSymbolicLink(url) {
            throw MemoryError("메모리 파일이 심볼릭 링크입니다. 실제 파일로 바꿔 주세요.")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch {
            throw MemoryError("메모리 파일에 접근하지 못했습니다: \(error.localizedDescription)")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded: Memory
        do {
            decoded = try decoder.decode(Memory.self, from: data)
        } catch is DecodingError {
            if (try? JSONSerialization.jsonObject(with: data)) == nil {
                throw MemoryError("메모리 파일이 JSON이 아닙니다.")
            }
            throw MemoryError("메모리 파일의 모양이 다릅니다.")
        } catch {
            throw MemoryError("메모리 파일의 모양이 다릅니다.")
        }
        return try decoded.validated()
    }

    private func write(_ memory: Memory) throws(MemoryError) {
        if Self.isSymbolicLink(url) {
            throw MemoryError("메모리 파일이 심볼릭 링크입니다. 실제 파일로 바꿔 주세요.")
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try PrivateFile.write(try encoder.encode(memory), to: url)
        } catch {
            throw MemoryError("메모리 파일을 저장하지 못했습니다: \(error.localizedDescription)")
        }
    }

    /// 기존 메모리 파일을 읽는다. 없거나, 심볼릭 링크거나, 규칙에 맞지 않으면 nil이고 빈 메모리로 시작한다.
    private func importLegacy() -> Memory? {
        guard let legacyURL,
              !Self.isSymbolicLink(legacyURL),
              let data = try? Data(contentsOf: legacyURL)
        else { return nil }
        return try? LegacyMemory.parse(data, now: Date(), timeZone: timeZone)
    }

    /// 링크를 따라가지 않고 본다. `URL.resourceValues`는 값을 기억해 두므로 쓰지 않는다.
    private static func isSymbolicLink(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeSymbolicLink
    }
}

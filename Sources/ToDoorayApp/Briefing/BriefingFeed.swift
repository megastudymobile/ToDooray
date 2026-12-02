// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation
import Observation

/// 브리핑 창이 보여 주는 것: 보고 있는 날짜의 파일, 전날의 미처리 할 일, 창 자체의 선택. 보고 있는
/// 날짜, 그 전에 파일이 있는 날짜 하나, 날짜 이름 목록만 읽는다. 카드를 처리하면 오늘 파일에
/// `UserAction`을 덧붙일 뿐 앱 밖에는 아무것도 바꾸지 않는다.
@MainActor
@Observable
final class BriefingFeed {
    private(set) var shownDay: LocalDay
    private(set) var record: DayRecord
    private(set) var carryover: Carryover?
    private(set) var availableDays: [LocalDay] = []
    /// 보고 있는 날짜를 읽지 못한 이유. 읽었으면 nil.
    private(set) var loadError: String?
    var options = TranscriptOptions()
    var status: BriefingStatus = .off
    /// 창이 스크롤해 보여 줄 브리핑. 알림을 눌러 열 때만 있고, 다른 날짜로 가면 지운다.
    private(set) var focus: BriefingFocus?
    @ObservationIgnored private var focusSerial = 0

    @ObservationIgnored let store: BriefingStore
    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let timeZone: TimeZone

    init(store: BriefingStore, model: AppModel, timeZone: TimeZone = .current) {
        self.store = store
        self.model = model
        self.timeZone = timeZone
        let today = LocalDay(containing: model.now, in: timeZone)
        shownDay = today
        record = DayRecord(day: today)
    }

    var today: LocalDay { LocalDay(containing: model.now, in: timeZone) }

    var rows: [TranscriptRow] {
        if loadError != nil {
            return [
                .dayHeader(BriefingFormat.dayHeader(shownDay, today: today)),
                .empty(EmptyState(kind: .loadFailed, title: BriefingCopy.loadFailedTitle, message: loadError)),
            ]
        }
        return TranscriptModel.make(
            record: record,
            carryover: carryover,
            options: options,
            status: status,
            webBase: model.settings.webBase,
            now: model.now,
            timeZone: timeZone
        )
    }

    var dateBar: DateBar {
        DateBar.make(shown: shownDay, available: availableDays, today: today)
    }

    var footer: TranscriptFooter {
        TranscriptFooter.make(status: status, now: model.now, timeZone: timeZone)
    }

    /// `day`와 그 전에 파일이 있는 날짜를 읽는다. 읽지 못한 날짜는 빈 화면 대신 이유를 보여 준다.
    /// `focus`를 주면 그 브리핑으로 스크롤한다. 같은 브리핑을 다시 줘도 다시 스크롤한다.
    func show(_ day: LocalDay, focus briefingID: UUID? = nil) async {
        let previousDay = shownDay
        defer {
            if let briefingID {
                focusSerial += 1
                focus = BriefingFocus(rowID: TranscriptRow.briefingRowID(briefingID), serial: focusSerial)
            } else if day != previousDay {
                focus = nil
            }
        }
        let days: [LocalDay]
        do throws(BriefingStoreError) {
            days = try await store.availableDays()
        } catch {
            fail(day, error)
            return
        }
        availableDays = days
        do throws(BriefingStoreError) {
            let shown = try await store.record(for: day)
            let carryover: Carryover? = if let previous = days.last(where: { $0 < day }) {
                Carryover(previous: try await store.record(for: previous))
            } else {
                nil
            }
            if day != shownDay { options.expandedFull = [] }
            shownDay = day
            record = shown
            self.carryover = carryover
            loadError = nil
        } catch {
            fail(day, error)
        }
    }

    func reload() async {
        await show(shownDay)
    }

    /// 현재 시각으로 행동을 덧붙이고, 보고 있는 날짜를 다시 읽는다.
    func act(_ kind: UserAction.Kind) async throws(BriefingStoreError) {
        try await store.append(UserAction(kind, at: model.now))
        await reload()
    }

    /// 이전 전체 브리핑을 접거나 펼친다.
    func toggleFull(_ id: UUID) {
        if options.expandedFull.contains(id) {
            options.expandedFull.remove(id)
        } else {
            options.expandedFull.insert(id)
        }
    }

    /// 창을 닫을 때 부른다. 지금 화면에 있는 것은 다음에 본 것으로 친다.
    func markSeen() {
        options.seenUntil = model.now
    }

    /// 창을 열 때 부른다. 메뉴바의 "새 요청" 표시를 지운다.
    func opened() {
        model.handleBriefing(.unreadSeen)
    }

    private func fail(_ day: LocalDay, _ error: BriefingStoreError) {
        shownDay = day
        record = DayRecord(day: day)
        carryover = nil
        loadError = Self.describe(error)
    }

    static func describe(_ error: BriefingStoreError) -> String {
        switch error {
        case .corrupt(let day, _): "\(day) 기록 파일의 형식이 맞지 않습니다. 파일은 그대로 두었습니다."
        case .invalidRecord: "기록을 저장하지 못했습니다."
        case .fileSystem(let path, let detail): "\(path): \(detail)"
        }
    }
}

/// 창이 스크롤할 줄. `serial`이 바뀌면 같은 줄이라도 다시 스크롤한다.
struct BriefingFocus: Equatable {
    var rowID: String
    var serial: Int
}

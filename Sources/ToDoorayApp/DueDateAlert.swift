// Author: JunyoungJung · 2026-12-08
import AppKit
import DooraySync
import SwiftUI

/// 우클릭 메뉴 "마감일 변경 ▸ 날짜 고르기…"의 알럿. 달력과 시각 칸으로 새 마감을 고른다.
///
/// 패널 안에 달력을 펼치면 패널이 길어지고, 패널 밖으로 펼치면 다른 곳을 누른 것으로 보여 패널이 닫힌다.
/// 그래서 알럿 창으로 띄운다. `runModal()`은 알럿이 떠 있는 동안 메인 액터의 작업(동기화·브리핑 감시)을
/// 멈추므로 쓰지 않고, 알럿 창을 그냥 띄운 뒤 버튼을 직접 받는다. 한 번에 하나만 띄운다.
@MainActor
final class DueDateAlert: NSObject {
    private static var current: DueDateAlert?

    /// 떠 있는 알럿 창. 패널은 이 창을 누를 때 닫지 않는다.
    static var window: NSWindow? { current?.alert.window }

    private let alert = NSAlert()
    private let pick: DuePick
    private let onFinish: (Date?) -> Void

    /// 알럿을 띄운다. 고르면 새 마감, 취소하면 nil로 `onFinish`를 부른다. 떠 있던 알럿은 취소한다.
    static func show(for task: DoorayTask, now: Date, calendar: Calendar = .current, onFinish: @escaping (Date?) -> Void) {
        cancel()
        let initial = DuePreset.initialPick(for: task, now: now, calendar: calendar)
        let shown = DueDateAlert(task: task, initial: initial, now: now, calendar: calendar, onFinish: onFinish)
        current = shown
        shown.present()
    }

    /// 떠 있는 알럿을 고르지 않고 닫는다. 패널이 닫힐 때도 부른다.
    static func cancel() {
        current?.finish(with: nil)
    }

    private init(task: DoorayTask, initial: Date, now: Date, calendar: Calendar, onFinish: @escaping (Date?) -> Void) {
        pick = DuePick(date: initial)
        self.onFinish = onFinish
        super.init()

        alert.messageText = Copy.pickDueTitle
        alert.informativeText = Copy.editTarget(task)
        let picker = NSHostingView(rootView: DuePickerView(pick: pick, now: now, calendar: calendar))
        picker.setFrameSize(picker.fittingSize)
        alert.accessoryView = picker
        let confirm = alert.addButton(withTitle: Copy.pickDueConfirm)
        confirm.target = self
        confirm.action = #selector(confirmPressed)
        let cancel = alert.addButton(withTitle: Copy.editCancel)
        cancel.target = self
        cancel.action = #selector(cancelPressed)
        cancel.keyEquivalent = "\u{1b}"
        alert.layout()
        fillWidth(picker, now: now, calendar: calendar)
    }

    /// 배치된 알럿에서 달력의 왼쪽 끝부터 버튼의 오른쪽 끝까지가 본문 폭이다. 달력을 그 폭으로 다시 그린다.
    /// NSAlert가 아이콘을 위에 둘지 옆에 둘지는 보조 뷰의 크기로 스스로 정하므로, 폭을 미리 정하지 않고 잰다.
    private func fillWidth(_ picker: NSHostingView<DuePickerView>, now: Date, calendar: Calendar) {
        let left = picker.convert(picker.bounds, to: nil).minX
        guard let right = alert.buttons.map({ $0.convert($0.bounds, to: nil).maxX }).max() else { return }
        let width = (right - left).rounded(.down)
        guard width > picker.frame.width else { return }
        picker.rootView = DuePickerView(pick: pick, now: now, calendar: calendar, width: width)
        picker.setFrameSize(picker.fittingSize)
        alert.layout()
    }

    private func present() {
        let window = alert.window
        // 패널(.popUpMenu)보다 위에 띄운다.
        window.level = .popUpMenu + 1
        window.center()
        // NSAlert는 `runModal()` 안에서 창을 서서히 드러낸다. 직접 띄우므로 처음부터 보이게 한다.
        window.alphaValue = 1
        // 메뉴바 앱은 평소에 활성화하지 않으므로, 알럿이 키 입력을 받게 앞으로 나온다.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func confirmPressed() {
        finish(with: pick.date)
    }

    @objc private func cancelPressed() {
        finish(with: nil)
    }

    private func finish(with due: Date?) {
        guard Self.current === self else { return }
        Self.current = nil
        alert.window.orderOut(nil)
        onFinish(due)
    }
}

/// 알럿에서 고르는 중인 새 마감과 보고 있는 달.
@MainActor
@Observable
final class DuePick {
    var date: Date
    /// 달력이 보여 주는 달. 그 달의 아무 날이다.
    var month: Date

    init(date: Date) {
        self.date = date
        month = date
    }
}

/// 달력 한 달의 칸. 일요일부터 6주 42칸이고, 앞뒤 달의 날로 빈칸을 채운다. 달마다 줄 수가 같아야
/// 달을 넘길 때 알럿의 높이가 흔들리지 않는다.
enum MonthGrid {
    static let weekCount = 6

    /// 각 칸의 0시.
    static func days(showing month: Date, calendar: Calendar) -> [Date] {
        let first = calendar.dateInterval(of: .month, for: month)?.start ?? calendar.startOfDay(for: month)
        // 일요일이 1이다.
        let leading = calendar.component(.weekday, from: first) - 1
        let start = calendar.date(byAdding: .day, value: -leading, to: first) ?? first
        return (0..<weekCount * 7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }
}

/// 알럿 너비를 채우는 달력과 그 아래 시각 칸. AppKit의 그래픽 달력은 크기가 고정이라 직접 그린다.
struct DuePickerView: View {
    @Bindable var pick: DuePick
    let now: Date
    let calendar: Calendar
    /// 알럿 본문의 폭. 처음에는 가장 좁게 그리고, 알럿이 배치된 뒤 본문 폭으로 넓힌다(`DueDateAlert.fillWidth`).
    var width: CGFloat = 216

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            VStack(spacing: 2) {
                LazyVGrid(columns: columns, spacing: 0) {
                    ForEach(Format.weekdays, id: \.self) { name in
                        Text(name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(height: 20)
                    }
                }
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(MonthGrid.days(showing: pick.month, calendar: calendar), id: \.self) { day in
                        DayCell(
                            day: calendar.component(.day, from: day),
                            isSelected: calendar.isDate(day, inSameDayAs: pick.date),
                            isToday: calendar.isDate(day, inSameDayAs: now),
                            isInMonth: calendar.isDate(day, equalTo: pick.month, toGranularity: .month)
                        ) { select(day) }
                    }
                }
            }
            HStack(spacing: 8) {
                Text(Copy.pickDueTime).foregroundStyle(.secondary)
                DatePicker(Copy.pickDueTime, selection: $pick.date, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .datePickerStyle(.stepperField)
            }
        }
        .frame(width: width)
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
    }

    private var header: some View {
        HStack(spacing: 2) {
            Text(Format.yearMonth(pick.month, calendar)).font(.headline)
            Spacer()
            MonthButton(symbol: "chevron.left", label: Copy.pickDuePreviousMonth) { moveMonth(by: -1) }
            MonthButton(symbol: "circle.fill", label: Copy.pickDueThisMonth, size: 7) { pick.month = now }
            MonthButton(symbol: "chevron.right", label: Copy.pickDueNextMonth) { moveMonth(by: 1) }
        }
    }

    private func moveMonth(by months: Int) {
        pick.month = calendar.date(byAdding: .month, value: months, to: pick.month) ?? pick.month
    }

    /// 고른 날에 지금 고른 시각을 붙인다. 앞뒤 달의 날을 고르면 그 달로 넘어간다.
    private func select(_ day: Date) {
        pick.date = DuePreset.dueDate(on: day, keepingTimeOf: pick.date, calendar: calendar)
        pick.month = day
    }
}

private struct DayCell: View {
    let day: Int
    let isSelected: Bool
    let isToday: Bool
    let isInMonth: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("\(day)")
                .font(.body.monospacedDigit().weight(isToday || isSelected ? .semibold : .regular))
                .foregroundStyle(textStyle)
                .frame(width: 32, height: 32)
                .background {
                    if isSelected { Circle().fill(Color.accentColor) }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var textStyle: AnyShapeStyle {
        if isSelected { return AnyShapeStyle(.white) }
        if isToday { return AnyShapeStyle(Color.accentColor) }
        return isInMonth ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary)
    }
}

private struct MonthButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 12
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(label)
        .accessibilityLabel(label)
    }
}

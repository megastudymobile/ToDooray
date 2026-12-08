// Author: JunyoungJung · 2026-12-08
import DooraySync
import SwiftUI

/// "표시할 업무" 탭의 오래 밀린 업무 기준. 고른 일수보다 마감이 더 지난 업무를 패널에서 접고 메뉴바
/// "마감 지남" 숫자에서 뺀다.
struct StaleOverdueSection: View {
    let model: AppModel

    var body: some View {
        Section {
            Picker("오래 밀린 업무로 접기", selection: Binding(
                get: { model.display.staleAfterDays },
                set: { model.setStaleAfterDays($0) }
            )) {
                ForEach(TaskDisplay.staleChoices, id: \.self) { days in
                    Text(Copy.staleChoice(days)).tag(days)
                }
            }
        } header: {
            Text("마감 지난 업무")
        } footer: {
            Text("고른 일수보다 마감이 더 지난 업무는 패널 아래에 접어 두고, 메뉴 막대의 \"마감 지남\" 숫자에서 빼요.")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 패널에서 직접 숨긴 업무의 목록. 지금 효력이 있는 숨김만 보여 주고, 하나씩 또는 한 번에 다시 보이게 한다.
struct HiddenTasksSection: View {
    let model: AppModel

    /// 목록이 길어도 창이 화면을 넘지 않게 이 높이를 넘으면 스크롤한다.
    private static let maxListHeight: CGFloat = 180

    var body: some View {
        let entries = model.display.activeHidden(in: model.state.snapshot?.tasks ?? [], now: model.now)
        Section {
            if entries.isEmpty {
                Text("숨긴 업무가 없어요. 패널에서 업무를 우클릭해 숨길 수 있어요.")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.labelSecondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Space.s8) {
                        ForEach(entries, id: \.id) { entry in
                            HiddenTaskRow(
                                task: entry.task,
                                until: Copy.hiddenUntil(entry.task.until, now: model.now, calendar: .current)
                            ) { model.unhide(entry.id) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: Self.maxListHeight)
                .fixedSize(horizontal: false, vertical: entries.count < 5)
                Button("모두 다시 보기", action: model.unhideAll)
            }
        } header: {
            Text("직접 숨긴 업무")
        } footer: {
            Text("숨긴 업무도 마감이 바뀌면 다시 보여요.")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct HiddenTaskRow: View {
    let task: TaskDisplay.HiddenTask
    let until: String
    let show: () -> Void

    var body: some View {
        HStack(spacing: DS.Space.s8) {
            VStack(alignment: .leading, spacing: DS.Space.s2) {
                Text(task.subject).lineLimit(1)
                Text("\(task.key) · \(until)")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.labelSecondary)
            }
            Spacer(minLength: DS.Space.s8)
            Button("다시 보기", action: show)
                .controlSize(.small)
        }
    }
}

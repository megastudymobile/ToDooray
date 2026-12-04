// Author: JunyoungJung · 2026-12-02
import Briefing
import SwiftUI

/// 요일별 업무 시간 시트 (와이어프레임 12번). 설정 탭과 처음 켜기가 함께 쓴다.
///
/// 칸을 고치는 동안에는 아무것도 저장하지 않는다. "저장"을 누를 때 검사를 통과한 값만 넘긴다.
struct HoursSheet: View {
    let interval: Int
    let onSave: (WorkHours) -> Void
    let onCancel: () -> Void

    @State private var draft: HoursDraft

    init(hours: WorkHours, interval: Int, onSave: @escaping (WorkHours) -> Void, onCancel: @escaping () -> Void) {
        self.interval = interval
        self.onSave = onSave
        self.onCancel = onCancel
        _draft = State(initialValue: HoursDraft(hours))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s16) {
            VStack(alignment: .leading, spacing: DS.Space.s4) {
                Text("요일별 업무 시간").font(DS.Typography.headline)
                Text("브리핑은 이 시간 안에서만 조회하고 알립니다.")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.labelSecondary)
            }

            dayGrid
            preview

            VStack(alignment: .leading, spacing: DS.Space.s2) {
                Text("메일과 업무는 직전 근무일의 퇴근 시각 이후에 온 것부터 읽습니다.")
                Text("퇴근은 출근보다 늦어야 하고, 근무일이 하나 이상 있어야 저장됩니다.")
                Text("잠자기에서 깨어났을 때 지나친 실행은 업무 시간 안일 때만 한 번 보충합니다.")
            }
            .font(DS.Typography.small)
            .foregroundStyle(DS.Palette.labelSecondary)

            HStack {
                Button("기본값으로") { draft = HoursDraft(.standard) }
                Spacer()
                Button("취소", role: .cancel, action: onCancel).keyboardShortcut(.cancelAction)
                Button("저장", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(saved == nil)
            }
        }
        .padding(DS.Space.s20)
        .frame(width: 460)
    }

    private var saved: WorkHours? {
        try? draft.validated().get()
    }

    private var dayGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: DS.Space.s10, verticalSpacing: DS.Space.s6) {
            GridRow {
                Text("근무일")
                Text("출근")
                Text("")
                Text("퇴근")
                Text("")
            }
            .font(DS.Typography.smallStrong)
            .foregroundStyle(DS.Palette.labelSecondary)

            ForEach(Weekday.allCases, id: \.self) { weekday in
                GridRow {
                    Toggle(BriefingText.weekdayName(weekday), isOn: $draft[weekday].isWorkDay)
                        .toggleStyle(.checkbox)
                        .frame(width: 56, alignment: .leading)
                    let fieldsToFix = draft.fieldsToFix(on: weekday)
                    timeField(
                        $draft[weekday].start,
                        label: "\(BriefingText.weekdayName(weekday))요일 출근",
                        needsFix: fieldsToFix.contains(.start)
                    )
                    .disabled(!draft[weekday].isWorkDay)
                    Text("~").foregroundStyle(DS.Palette.labelSecondary)
                    timeField(
                        $draft[weekday].end,
                        label: "\(BriefingText.weekdayName(weekday))요일 퇴근",
                        needsFix: fieldsToFix.contains(.end)
                    )
                    .disabled(!draft[weekday].isWorkDay)
                    note(for: weekday)
                }
            }
        }
        .padding(DS.Space.s12)
        // 와이어프레임 05-2: 표 상자는 아래 미리 보기 상자처럼 시트 너비를 다 채운다.
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Palette.windowBg, in: RoundedRectangle(cornerRadius: DS.Radius.row))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.row).strokeBorder(DS.Palette.divider))
    }

    /// 시각 칸. 고쳐야 하는 칸은 테두리를 빨갛게 덧그린다. 칸 자체는 시스템이 그린다.
    private func timeField(_ text: Binding<String>, label: String, needsFix: Bool) -> some View {
        TextField(label, text: text, prompt: Text("09:30"))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .monospacedDigit()
            .overlay {
                if needsFix {
                    RoundedRectangle(cornerRadius: DS.Radius.control)
                        .strokeBorder(DS.Palette.danger)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: 70)
            .accessibilityLabel(label)
    }

    @ViewBuilder
    private func note(for weekday: Weekday) -> some View {
        if let problem = draft.problem(on: weekday) {
            Text(problem == .notATime(weekday) ? "HH:MM으로 적기" : "퇴근이 출근보다 빠름")
                .font(DS.Typography.small)
                .foregroundStyle(DS.Palette.danger)
        } else if !draft[weekday].isWorkDay {
            Text("쉬는 날").font(DS.Typography.small).foregroundStyle(DS.Palette.labelSecondary)
        } else if draft.differsFromOthers(weekday) {
            Text("다른 요일과 다름").font(DS.Typography.small).foregroundStyle(DS.Palette.labelSecondary)
        } else {
            Text("")
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: DS.Space.s6) {
            Text("전체 브리핑 실행 시각 미리 보기 · \(BriefingText.intervalName(interval))마다")
                .font(DS.Typography.smallStrong)
                .foregroundStyle(DS.Palette.labelSecondary)
            switch draft.validated() {
            case .success(let hours):
                Grid(alignment: .leading, horizontalSpacing: DS.Space.s12, verticalSpacing: DS.Space.s4) {
                    ForEach(BriefingText.runTimeLines(hours, every: interval), id: \.days) { line in
                        GridRow {
                            Text(line.days).foregroundStyle(DS.Palette.labelSecondary)
                            Text(line.times).monospacedDigit()
                        }
                    }
                }
                .font(DS.Typography.caption)
            case .failure(let problem):
                Text(problem.message).font(DS.Typography.caption).foregroundStyle(DS.Palette.danger)
            }
            Text("각 요일의 출근 시각부터 주기마다 실행하고, 그날 퇴근 시각을 넘기지 않습니다.")
                .font(DS.Typography.small)
                .foregroundStyle(DS.Palette.labelSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Space.s12)
        .background(DS.Palette.formSection, in: RoundedRectangle(cornerRadius: DS.Radius.row))
    }

    private func save() {
        guard let saved else { return }
        onSave(saved)
    }
}

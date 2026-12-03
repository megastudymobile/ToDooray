// Author: JunyoungJung · 2026-12-02
import SwiftUI

/// 그날 보여 줄 것이 없는 이유와 사용자가 할 수 있는 일.
struct EmptyStateView: View {
    let state: EmptyState
    let perform: (TranscriptAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(state.title).font(.system(size: 15, weight: .semibold))
            if let message = state.message {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !state.buttons.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(state.buttons.enumerated()), id: \.offset) { index, button in
                        if index == 0 {
                            Button(button.title) { run(button.action) }
                                .buttonStyle(.borderedProminent)
                                .disabled(!button.isEnabled)
                        } else {
                            Button(button.title) { run(button.action) }
                                .disabled(!button.isEnabled)
                        }
                    }
                }
                .padding(.top, 4)
            }
            if let note = state.note {
                Text(note).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Palette.bubbleBg, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DS.Palette.bubbleBorder, lineWidth: 1))
        .padding(.top, 8)
    }

    /// 브리핑 켜기와 업무 시간 바꾸기는 이후 버전에서 들어오므로 여기서는 버튼을 끈 채 아무것도 하지
    /// 않는다.
    private func run(_ action: EmptyState.Action) {
        switch action {
        case .showDay(let day): perform(.showDay(day))
        case .openSettings: perform(.openSettings)
        case .briefNow: perform(.briefNow)
        case .turnOn, .changeHours: break
        }
    }
}

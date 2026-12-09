// Author: JunyoungJung · 2026-12-08
import SwiftUI

/// 브리핑 탭 실시간 브리핑 구획의 Jev 판정 행. 키를 저장하면 토글이 켜지고, 키를 지우면 꺼진다.
/// 토글만 꺼서 트리거 규칙으로 돌아갈 수 있다. 키가 없으면 토글을 켤 수 없다.
struct JevRows: View {
    let jev: JevConnection

    @State private var draft = ""
    /// 저장·삭제하지 못한 이유.
    @State private var problem: String?

    var body: some View {
        Toggle("Jev 판정으로 트리거 정하기", isOn: Binding(get: { jev.isEnabled }, set: { jev.setEnabled($0) }))
            .disabled(!jev.hasKey && !jev.isEnabled)
        VStack(alignment: .leading, spacing: DS.Space.s6) {
            HStack(spacing: DS.Space.s12) {
                LabeledContent("TypeSafe API 키") {
                    SecureField("TypeSafe API 키", text: $draft, prompt: Text(jev.hasKey ? "저장됨" : "키를 넣으면 Jev 판정이 켜집니다"))
                        .labelsHidden()
                        .onSubmit(save)
                }
                Button("저장", action: save)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if jev.hasKey {
                    Button("키 지우기", action: delete)
                }
            }
            if let problem {
                Text(problem)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.labelSecondary)
            }
        }
    }

    private func save() {
        do throws(JevConnection.SaveError) {
            try jev.save(draft)
            draft = ""
            problem = nil
        } catch {
            problem = Self.describe(error)
        }
    }

    private func delete() {
        do throws(JevConnection.SaveError) {
            try jev.delete()
            problem = nil
        } catch {
            problem = Self.describe(error)
        }
    }

    static func describe(_ error: JevConnection.SaveError) -> String {
        switch error {
        case .malformed: "키가 비어 있거나 공백·줄바꿈이 들어 있어요"
        case .keychain(let status): "키체인에 저장하지 못했어요 (\(status))"
        }
    }

    /// 구획 아래 설명.
    static let note = "Jev 판정이 켜져 있으면 메신저 메시지를 TypeSafe의 Jev에 보내 나에게 요청하는지, 방 전체에 업무를 지시하는지, 지금 장애를 알리는지 묻고, 그 확률로 브리핑할지 정합니다. 장애로 판정되면 기다리지 않고 바로 브리핑합니다. Jev 호출이 실패한 메시지는 트리거 규칙(1:1 방, 내 이름, 긴급 낱말)으로 정합니다. 전체 브리핑이 소속을 묻는 사람이 있으면 그 사람이 쓴 메시지와 업무 글도 보내, 메모리에 있는 팀 가운데 어느 팀인지 묻고 확실할 때만 확인 요청 칸에 추정으로 채웁니다. 키는 키체인에만 저장합니다."
}

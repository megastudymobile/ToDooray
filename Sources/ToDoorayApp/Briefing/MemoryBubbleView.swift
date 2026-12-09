// Author: JunyoungJung · 2026-12-02
import Briefing
import SwiftUI

/// 확인 요청 (와이어프레임 07-4의 1번). 묶음 안 메시지 상자 하나에 질문, 칸, 단추를 담는다.
/// 묻는 칸에 바로 답하고 "저장"하면 직접 입력으로 남는다.
struct QuestionBubbleView: View {
    let bubble: QuestionBubble
    var emphasized = false
    let perform: (TranscriptAction) -> Void

    @State private var values: [MemoryField: String] = [:]

    var body: some View {
        BriefingThread(label: bubble.label, emphasized: emphasized) {
            MessageBox {
                MessageBoxTitle(text: bubble.title)
                Text(bubble.detail)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.labelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                // 와이어프레임 07-4: 브리핑 탭에서는 칸 이름을 안내 글로 쓴다. 메모리 창은 예시를 쓴다(08-1).
                AnswerFields(form: bubble.form, values: $values, placeholder: .label)
                if let error = bubble.error {
                    Text(error).font(DS.Typography.caption).foregroundStyle(DS.Palette.danger)
                }
                HStack(spacing: DS.Space.s6) {
                    Button(MemoryCopy.save) { perform(.answerAsk(bubble.topic, values)) }
                        .buttonStyle(.borderedProminent)
                        .disabled(AnswerForm.answers(values, keepingBlanks: false).isEmpty)
                    Button(MemoryCopy.mute) { perform(.muteAsk(bubble.topic)) }
                    Spacer(minLength: 0)
                    Button(MemoryCopy.open) { perform(.openMemory) }
                        .buttonStyle(.link)
                        .font(DS.Typography.caption)
                }
                .controlSize(.small)
            }
        }
        .onAppear { values = AnswerFields.initialValues(bubble.form) }
        .onChange(of: bubble.form) { values = AnswerFields.initialValues(bubble.form) }
    }
}

/// 판단 규칙 제안. "할 일 아님"을 누른 카드로 만든 문장을 그대로 저장하거나 고쳐서 저장한다.
/// 묶음 안 메시지 상자 하나에 담고, 문장은 입력 칸 모양으로 보인다.
struct RuleSuggestionBubbleView: View {
    let bubble: RuleSuggestionBubble
    var emphasized = false
    let perform: (TranscriptAction) -> Void

    @State private var editing = false

    var body: some View {
        BriefingThread(label: bubble.label, emphasized: emphasized) {
            MessageBox {
                MessageBoxTitle(text: MemoryCopy.ruleTitle)
                if editing, bubble.saved == nil {
                    TextField(MemoryCopy.newRulePlaceholder, text: Binding(get: { bubble.text }, set: { perform(.editRule($0)) }), axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(DS.Typography.body)
                        .onSubmit { editing = false }
                } else {
                    Text(bubble.text)
                        .font(DS.Typography.body)
                        .padding(.horizontal, DS.Space.s10)
                        .padding(.vertical, DS.Space.s8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DS.Palette.cardBg, in: .rect(cornerRadius: DS.Radius.row))
                        .overlay(RoundedRectangle(cornerRadius: DS.Radius.row).strokeBorder(DS.Palette.cardBorder, lineWidth: DS.Stroke.thin))
                }
                if let error = bubble.error {
                    Text(error).font(DS.Typography.caption).foregroundStyle(DS.Palette.danger)
                }
                if let saved = bubble.saved {
                    HStack(spacing: DS.Space.s6) {
                        Text(saved).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
                        Spacer(minLength: 0)
                        Button(MemoryCopy.open) { perform(.openMemory) }
                            .buttonStyle(.link)
                            .font(DS.Typography.caption)
                    }
                } else {
                    HStack(spacing: DS.Space.s6) {
                        Button(MemoryCopy.saveRule) {
                            editing = false
                            perform(.saveRule)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(bubble.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button(MemoryCopy.editRule) { editing.toggle() }
                        Button(MemoryCopy.onlyOnce) { perform(.dismissRule) }
                    }
                    .controlSize(.small)
                }
            }
        }
    }
}

/// 확인 요청 답하기와 항목 고치기의 칸들. 상태는 고르고, 나머지는 한 줄로 적는다.
struct AnswerFields: View {
    /// 빈 칸에 보이는 안내 글.
    enum Placeholder {
        /// `예: 파트장`처럼 적을 값의 예시. 메모리 창(08-1).
        case example
        /// 칸 이름. 브리핑 탭의 확인 요청(07-4).
        case label
    }

    let form: AnswerForm
    @Binding var values: [MemoryField: String]
    var placeholder = Placeholder.example

    static func initialValues(_ form: AnswerForm) -> [MemoryField: String] {
        Dictionary(uniqueKeysWithValues: form.fields.map { ($0.field, $0.initial) })
    }

    var body: some View {
        ForEach(form.fields) { field in
            VStack(alignment: .leading, spacing: DS.Space.s4) {
                // DS AnswerField: 추정 값 그대로일 때만 칸 이름 옆에 한 단계 흐린 글로 출처를 적는다.
                HStack(spacing: DS.Space.s6) {
                    Text(field.label).foregroundStyle(DS.Palette.labelSecondary)
                    if let note = field.guessNote, field.showsGuess(for: values[field.field] ?? "") {
                        Text(note).foregroundStyle(DS.Palette.labelTertiary).lineLimit(1)
                    }
                }
                .font(DS.Typography.caption)
                if field.choices.isEmpty {
                    TextField(placeholder == .label ? field.label : field.placeholder, text: binding(field.field))
                        .textFieldStyle(.roundedBorder)
                        .font(DS.Typography.body)
                } else {
                    Picker(field.label, selection: binding(field.field)) {
                        Text("모름").tag("")
                        ForEach(field.choices, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
    }

    private func binding(_ field: MemoryField) -> Binding<String> {
        Binding(get: { values[field] ?? "" }, set: { values[field] = $0 })
    }
}

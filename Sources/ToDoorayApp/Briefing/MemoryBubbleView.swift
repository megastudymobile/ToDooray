// Author: JunyoungJung · 2026-12-02
import Briefing
import SwiftUI

/// 확인 요청 버블 (와이어프레임 4번). 묻는 칸에 바로 답하고 "저장"하면 직접 입력으로 남는다.
struct QuestionBubbleView: View {
    let bubble: QuestionBubble
    let perform: (TranscriptAction) -> Void

    @State private var values: [MemoryField: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            BubbleLabel(text: bubble.label)
            BriefingBubble {
                BubbleTitle(text: bubble.title)
                Text(bubble.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                AnswerFields(form: bubble.form, values: $values)
                if let error = bubble.error {
                    Text(error).font(.system(size: 12)).foregroundStyle(.red)
                }
                HStack(spacing: 6) {
                    Button(MemoryCopy.save) { perform(.answerAsk(bubble.topic, values)) }
                        .buttonStyle(.borderedProminent)
                        .disabled(AnswerForm.answers(values, keepingBlanks: false).isEmpty)
                    Button(MemoryCopy.mute) { perform(.muteAsk(bubble.topic)) }
                    Spacer(minLength: 0)
                    Button(MemoryCopy.open) { perform(.openMemory) }
                        .buttonStyle(.link)
                        .font(.system(size: 12))
                }
                .controlSize(.small)
            }
        }
        .onAppear { values = AnswerFields.initialValues(bubble.form) }
        .onChange(of: bubble.form) { values = AnswerFields.initialValues(bubble.form) }
    }
}

/// 판단 규칙 제안 버블. "할 일 아님"을 누른 카드로 만든 문장을 그대로 저장하거나 고쳐서 저장한다.
struct RuleSuggestionBubbleView: View {
    let bubble: RuleSuggestionBubble
    let perform: (TranscriptAction) -> Void

    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            BubbleLabel(text: bubble.label)
            BriefingBubble {
                BubbleTitle(text: MemoryCopy.ruleTitle)
                if editing, bubble.saved == nil {
                    TextField(MemoryCopy.newRulePlaceholder, text: Binding(get: { bubble.text }, set: { perform(.editRule($0)) }), axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13))
                        .onSubmit { editing = false }
                } else {
                    Text(bubble.text)
                        .font(.system(size: 13))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(BubbleStyle.cardBackground, in: .rect(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(BubbleStyle.cardBorder, lineWidth: 1))
                }
                if let error = bubble.error {
                    Text(error).font(.system(size: 12)).foregroundStyle(.red)
                }
                if let saved = bubble.saved {
                    HStack(spacing: 6) {
                        Text(saved).font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button(MemoryCopy.open) { perform(.openMemory) }
                            .buttonStyle(.link)
                            .font(.system(size: 12))
                    }
                } else {
                    HStack(spacing: 6) {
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
    let form: AnswerForm
    @Binding var values: [MemoryField: String]

    static func initialValues(_ form: AnswerForm) -> [MemoryField: String] {
        Dictionary(uniqueKeysWithValues: form.fields.map { ($0.field, $0.initial) })
    }

    var body: some View {
        ForEach(form.fields) { field in
            VStack(alignment: .leading, spacing: 4) {
                Text(field.label).font(.system(size: 12)).foregroundStyle(.secondary)
                if field.choices.isEmpty {
                    TextField(field.placeholder, text: binding(field.field))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13))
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

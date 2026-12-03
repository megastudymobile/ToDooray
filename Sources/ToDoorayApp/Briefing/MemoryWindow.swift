// Author: JunyoungJung · 2026-12-02
import AppKit
import Briefing
import SwiftUI

/// 메모리 창 (와이어프레임 08-1). 설정 창의 브리핑 탭과 확인 요청 버블에서 연다.
@MainActor
final class MemoryWindowController {
    let feed: MemoryFeed
    /// 창 안의 선택. 디버그 콘솔이 탭을 바꿀 때 쓴다.
    let selection = MemorySelection()
    private var window: NSWindow?

    static let defaultSize = NSSize(width: 500, height: 880)

    init(feed: MemoryFeed) {
        self.feed = feed
    }

    var visibleWindow: NSWindow? { window?.isVisible == true ? window : nil }

    /// 메모리를 다시 읽은 뒤 창을 연다.
    func show() async {
        await feed.reload()
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // 와이어프레임처럼 창을 열 때 입력 칸에 포커스를 두지 않는다. AppKit은 처음 키 창이 될 때 첫 입력 칸을
        // 고르므로, 열자마자 글자가 선택된 칸에 잘못 입력하지 않게 포커스를 비운다. Tab으로는 그대로 옮겨 간다.
        window.makeFirstResponder(nil)
    }

    private func makeWindow() -> NSWindow {
        let content = NSHostingController(rootView: MemoryView(feed: feed, selection: selection))
        content.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = content
        window.title = MemoryCopy.windowTitle
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 420, height: 400)
        window.setContentSize(Self.defaultSize)
        window.center()
        return window
    }
}

/// 메모리 창에서 고른 것.
@MainActor
@Observable
final class MemorySelection {
    var tab = MemoryKind.person
}

struct MemoryView: View {
    let feed: MemoryFeed
    @Bindable var selection: MemorySelection

    @State private var message: String?
    @State private var confirmsClear = false
    /// "사람 추가"를 눌러 새 항목을 적는 중이면 true.
    @State private var adding = false

    private var page: MemoryPage { feed.page }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.s14) {
                Text(MemoryCopy.intro).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
                if let error = feed.loadError {
                    Text(error).font(DS.Typography.caption).foregroundStyle(DS.Palette.danger)
                }
                if let message {
                    Text(message).font(DS.Typography.caption).foregroundStyle(DS.Palette.danger)
                }
                if !page.asks.isEmpty || !page.muted.isEmpty {
                    asksSection
                }
                meSection
                rulesSection
                entriesSection
                Divider()
                HStack(spacing: DS.Space.s8) {
                    Text(MemoryCopy.privacy).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
                    Spacer(minLength: DS.Space.s8)
                    Button(MemoryCopy.clearBriefing) { confirmsClear = true }
                        .disabled(page.briefingEntryCount == 0 && page.askCount == 0)
                }
            }
            .padding(DS.Space.s16)
            .disabled(feed.loadError != nil)
        }
        .frame(minWidth: 420, minHeight: 400)
        .background(DS.Palette.windowBg)
        .alert(MemoryCopy.clearBriefing, isPresented: $confirmsClear) {
            Button(MemoryCopy.clearAction, role: .destructive) { run { try await feed.clearBriefingEntries() } }
            Button(MemoryCopy.cancel, role: .cancel) {}
        } message: {
            Text(MemoryCopy.clearConfirm(entries: page.briefingEntryCount, asks: page.askCount))
        }
    }

    // MARK: 구획

    private var asksSection: some View {
        MemorySection(title: page.asksTitle, note: MemoryCopy.asksNote, dashed: !page.asks.isEmpty) {
            ForEach(Array(page.asks.enumerated()), id: \.element.id) { index, ask in
                AskRow(ask: ask, feed: feed, report: report)
                if index < page.asks.count - 1 { Divider() }
            }
            if !page.muted.isEmpty {
                DisclosureGroup(MemoryCopy.mutedTitle(page.muted.count)) {
                    ForEach(page.muted, id: \.self) { topic in
                        HStack {
                            Text("\(topic.kind.label) \(topic.name)").font(DS.Typography.body)
                            Spacer()
                            Button(MemoryCopy.reopen) { run { try await feed.reopen(topic) } }.controlSize(.small)
                        }
                    }
                }
                .font(DS.Typography.caption)
                .padding(.vertical, DS.Space.s6)
            }
        }
    }

    private var meSection: some View {
        MemorySection(title: MemoryCopy.me, note: MemoryCopy.meNote) {
            VStack(spacing: DS.Space.s8) {
                ForEach([MeField.team, .role, .focus], id: \.self) { field in
                    MeRow(field: field, stored: page.me[field] ?? "") { value in
                        run { try await feed.setMe(field, value) }
                    }
                }
            }
            .padding(.vertical, DS.Space.s4)
        }
    }

    private var rulesSection: some View {
        MemorySection(title: MemoryCopy.rules, note: MemoryCopy.rulesNote) {
            ForEach(page.rules) { rule in
                HStack(spacing: DS.Space.s8) {
                    Text("\(rule.number)").font(DS.Typography.bodyStrong)
                    Text(rule.text).font(DS.Typography.body).frame(maxWidth: .infinity, alignment: .leading)
                    Button(MemoryCopy.removeRule) { run { try await feed.removeRule(number: rule.number) } }.controlSize(.small)
                }
                .frame(minHeight: 36)
                Divider()
            }
            NewRuleRow { text in
                run { try await feed.addRule(text) }
            }
            .padding(.vertical, DS.Space.s6)
        }
    }

    private var entriesSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.s6) {
            HStack(spacing: DS.Space.s8) {
                Picker("", selection: $selection.tab) {
                    ForEach(MemoryKind.allCases, id: \.self) { kind in
                        Text(MemoryCopy.tab(kind, count: page.counts[kind] ?? 0)).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button(MemoryCopy.add(selection.tab)) { adding = true }
                    .controlSize(.small)
                    .disabled(adding)
            }
            MemoryBox(dashed: false) {
                let entries = page.entries[selection.tab] ?? []
                if entries.isEmpty {
                    Text(MemoryCopy.empty(selection.tab)).font(DS.Typography.body).foregroundStyle(DS.Palette.labelSecondary).padding(.vertical, DS.Space.s10)
                }
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    EntryRow(entry: entry, feed: feed, report: report)
                    if index < entries.count - 1 { Divider() }
                }
                if adding {
                    Divider()
                    NewEntryRow(kind: selection.tab, feed: feed, report: report) { adding = false }
                        .padding(.vertical, DS.Space.s6)
                }
            }
            .onChange(of: selection.tab) { adding = false }
            if selection.tab == .person {
                Text(MemoryCopy.peopleNote).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
            }
            Text(MemoryCopy.otherTabsNote).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
        }
    }

    // MARK: 동작

    private func report(_ error: MemoryError?) {
        message = error?.message
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        Task { @MainActor in
            do {
                try await action()
                message = nil
            } catch {
                message = (error as? MemoryError)?.message ?? error.localizedDescription
            }
        }
    }
}

// MARK: - 줄

/// 확인 요청 한 줄. "답하기"를 누르면 그 자리에 칸이 펼쳐진다.
private struct AskRow: View {
    let ask: MemoryPage.Ask
    let feed: MemoryFeed
    let report: (MemoryError?) -> Void

    @State private var answering = false
    @State private var values: [MemoryField: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s8) {
            HStack(spacing: DS.Space.s8) {
                Text(ask.line).font(DS.Typography.body).frame(maxWidth: .infinity, alignment: .leading)
                Button(MemoryCopy.answer) {
                    values = AnswerFields.initialValues(ask.form)
                    answering.toggle()
                }
                .buttonStyle(.borderedProminent)
                Button(MemoryCopy.mute) { act { try await feed.mute(ask.topic) } }
            }
            .controlSize(.small)
            .frame(minHeight: 36)
            if answering {
                AnswerFields(form: ask.form, values: $values)
                HStack(spacing: DS.Space.s6) {
                    Button(MemoryCopy.save) { act { try await feed.answer(ask.topic, values) } }
                        .buttonStyle(.borderedProminent)
                        .disabled(AnswerForm.answers(values, keepingBlanks: false).isEmpty)
                    Button(MemoryCopy.cancel) { answering = false }
                }
                .controlSize(.small)
                .padding(.bottom, DS.Space.s6)
            }
        }
    }

    private func act(_ action: @escaping @MainActor () async throws -> Void) {
        Task { @MainActor in
            do {
                try await action()
                answering = false
                report(nil)
            } catch {
                report(error as? MemoryError ?? MemoryError(error.localizedDescription))
            }
        }
    }
}

/// 사람·프로젝트·용어 한 줄. "고치기"를 누르면 그 자리에 칸이 펼쳐진다.
private struct EntryRow: View {
    let entry: MemoryPage.Entry
    let feed: MemoryFeed
    let report: (MemoryError?) -> Void

    @State private var editing = false
    @State private var values: [MemoryField: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s8) {
            HStack(spacing: DS.Space.s8) {
                VStack(alignment: .leading, spacing: DS.Space.s2) {
                    Text(entry.name).font(DS.Typography.bodyStrong)
                    Text(entry.detail).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                AuthorBadge(text: entry.badge, isUser: entry.isUser)
                Button(MemoryCopy.edit) {
                    values = AnswerFields.initialValues(entry.form)
                    editing.toggle()
                }
                .controlSize(.small)
            }
            .frame(minHeight: 40)
            if editing {
                AnswerFields(form: entry.form, values: $values)
                HStack(spacing: DS.Space.s6) {
                    Button(MemoryCopy.save) { act { try await feed.saveEntry(entry.kind, name: entry.name, values) } }
                        .buttonStyle(.borderedProminent)
                    Button(MemoryCopy.remove, role: .destructive) { act { try await feed.removeEntry(entry.kind, name: entry.name) } }
                    Button(MemoryCopy.cancel) { editing = false }
                }
                .controlSize(.small)
                .padding(.bottom, DS.Space.s6)
            }
        }
    }

    private func act(_ action: @escaping @MainActor () async throws -> Void) {
        Task { @MainActor in
            do {
                try await action()
                editing = false
                report(nil)
            } catch {
                report(error as? MemoryError ?? MemoryError(error.localizedDescription))
            }
        }
    }
}

/// "사람 추가": 이름과 칸을 적고 저장하면 직접 입력 항목이 생긴다.
private struct NewEntryRow: View {
    let kind: MemoryKind
    let feed: MemoryFeed
    let report: (MemoryError?) -> Void
    let done: () -> Void

    @State private var name = ""
    @State private var values: [MemoryField: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s8) {
            TextField(MemoryCopy.namePlaceholder, text: $name)
                .textFieldStyle(.roundedBorder)
                .font(DS.Typography.body)
            AnswerFields(form: AnswerForm.edit(kind: kind, entry: nil), values: $values)
            HStack(spacing: DS.Space.s6) {
                Button(MemoryCopy.save) {
                    let given = values
                    Task { @MainActor in
                        do throws(MemoryError) {
                            try await feed.saveEntry(kind, name: name, AnswerForm.answers(given, keepingBlanks: false))
                            report(nil)
                            done()
                        } catch {
                            report(error)
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                Button(MemoryCopy.cancel, action: done)
            }
            .controlSize(.small)
        }
    }
}

private struct MeRow: View {
    let field: MeField
    let stored: String
    let save: (String) -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: DS.Space.s10) {
            Text(field.label).font(DS.Typography.body).frame(width: 110, alignment: .leading)
            TextField(field == .focus ? MemoryCopy.focusPlaceholder : "", text: $text)
                .textFieldStyle(.roundedBorder)
                .font(DS.Typography.body)
                .focused($focused)
                .onSubmit { save(text) }
        }
        .onAppear { text = stored }
        .onChange(of: stored) { text = stored }
        // 칸을 떠날 때도 저장한다.
        .onChange(of: focused) { if !focused, text != stored { save(text) } }
    }
}

private struct NewRuleRow: View {
    let add: (String) -> Void

    @State private var text = ""

    var body: some View {
        HStack(spacing: DS.Space.s8) {
            TextField(MemoryCopy.newRulePlaceholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .font(DS.Typography.body)
                .accessibilityLabel("새 판단 규칙")
                .onSubmit(submit)
            Button(MemoryCopy.addRule, action: submit)
                .controlSize(.small)
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func submit() {
        add(text)
        text = ""
    }
}

/// `직접 입력`은 실선, `브리핑 기록`은 점선 테두리.
private struct AuthorBadge: View {
    let text: String
    let isUser: Bool

    var body: some View {
        Text(text)
            .font(DS.Typography.small)
            .padding(.horizontal, DS.Space.s5)
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.chip).strokeBorder(
                    isUser ? DS.Palette.labelPrimary : DS.Palette.labelSecondary,
                    style: StrokeStyle(lineWidth: DS.Stroke.thin, dash: isUser ? [] : DS.Dash.chip)
                )
            )
    }
}

/// 제목, 흰 상자, 설명 한 줄로 된 구획.
private struct MemorySection<Content: View>: View {
    let title: String
    let note: String
    var dashed = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s6) {
            Text(title).font(DS.Typography.captionStrong).foregroundStyle(DS.Palette.labelSecondary)
            MemoryBox(dashed: dashed) { content }
            Text(note).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct MemoryBox<Content: View>: View {
    let dashed: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, DS.Space.s12)
            .padding(.vertical, DS.Space.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Palette.cardBg, in: .rect(cornerRadius: DS.Radius.card))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.card).strokeBorder(
                    dashed ? DS.Palette.accent : DS.Palette.bubbleBorder,
                    style: StrokeStyle(lineWidth: DS.Stroke.thin, dash: dashed ? DS.Dash.card : [])
                )
            )
    }
}

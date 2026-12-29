import SwiftUI

// 保存和丢弃都会删除 SwiftData 对象，弹窗及其退场动画只持有值快照。
private struct MemoReview: Identifiable {
    let id: UUID
    let text: String
    let reference: Date
    let suggestions: [Proposal]
    let problem: String?

    init(_ memo: VoiceMemo) {
        id = memo.id
        text = memo.text
        reference = memo.reference
        suggestions = memo.suggestions
        problem = memo.problem
    }
}

struct WidgetMemoList: View {
    @EnvironmentObject private var store: Notebook
    @State private var selection: MemoReview?

    var body: some View {
        let processing = store.processingVoiceIDs
        ForEach(store.voiceMemos) { memo in
            let item = MemoReview(memo)
            let busy = processing.contains(item.id)
            Button {
                guard selection == nil, !store.processingVoiceIDs.contains(item.id) else { return }
                selection = item
            } label: {
                HStack(spacing: 10) {
                    if busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: item.suggestions.isEmpty ? "exclamationmark.circle" : "waveform")
                            .foregroundStyle(item.suggestions.isEmpty ? Color.orange : Ink.blue)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("桌面语音 · \(status(item, busy: busy))").font(.subheadline.bold())
                        Text(item.text).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !busy { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
                }.surface(12).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(busy)
        }
        .sheet(item: $selection) { item in
            WidgetMemoSheet(item: item, edits: store.voiceEdits(item.suggestions))
        }
    }

    private func status(_ item: MemoReview, busy: Bool) -> String {
        if busy { return "整理中" }
        let count = item.suggestions.count
        if count == 0 { return item.problem == nil ? "整理中断" : "整理失败" }
        return count == 1 ? "待核对" : "\(count) 条待核对"
    }
}

private struct WidgetMemoSheet: View {
    let item: MemoReview
    @State var edits: [EditBuffer]
    @EnvironmentObject private var store: Notebook
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDiscard = false
    @State private var failure: String?

    private var current: VoiceMemo? {
        guard !store.processingVoiceIDs.contains(item.id) else { return nil }
        return store.voiceMemos.first { $0.id == item.id }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(item.text).textSelection(.enabled)
                } header: {
                    Text("语音原文 · \(item.reference.formatted(date: .abbreviated, time: .shortened))")
                }
                if edits.isEmpty || item.problem != nil { recovery }
                if !edits.isEmpty { fields }
                Section {
                    Button("丢弃这笔语音", role: .destructive) { confirmDiscard = true }
                        .confirmationDialog("丢弃这笔语音及其全部内容？", isPresented: $confirmDiscard, titleVisibility: .visible) {
                            Button("丢弃", role: .destructive) {
                                guard let memo = current else { return }
                                if store.discardVoice(memo) { dismiss() }
                                else { failure = "丢弃失败，请重试。" }
                            }
                            Button("取消", role: .cancel) {}
                        }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(edits.isEmpty ? "桌面语音" : "核对记录 · \(edits.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if !edits.isEmpty {
                        Button("保存") {
                            guard let memo = current else { return }
                            if store.saveVoice(memo, edits: edits) { dismiss() }
                            else { failure = "保存失败，请重试。" }
                        }.disabled(edits.contains { $0.value.cleanedTitle.isEmpty })
                    }
                }
            }
            .alert("桌面语音", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("好") {}
            } message: { Text(failure ?? "") }
        }
        .onChange(of: current != nil, initial: true) { _, available in
            if !available { dismiss() }
        }
    }

    private var fields: some View {
        ForEach($edits) { $edit in
            let id = edit.id
            if edits.count > 1, let index = edits.firstIndex(where: { $0.id == id }) {
                HStack {
                    Text("第 \(index + 1) 条").font(.subheadline.bold())
                    if edit.value.requiresConfirmation(at: .now) {
                        Text("请核对分类和时间").font(.footnote).foregroundStyle(.orange)
                    }
                    Spacer()
                    Button("移除", role: .destructive) { edits.removeAll { $0.id == id } }
                        .buttonStyle(.borderless)
                }
            }
            EntryFields(edit: $edit, calendar: store.calendar)
        }
    }

    private var recovery: some View {
        Section {
            Text(item.problem ?? "上次整理中断，请重试或手动编辑。")
                .font(.footnote).foregroundStyle(.orange)
            Button("重试分类", systemImage: "arrow.clockwise") {
                guard let memo = current else { return }
                store.retryVoice(memo)
                dismiss()
            }
            if edits.isEmpty {
                Button("手动编辑", systemImage: "square.and.pencil") {
                    let raw = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let title = String(raw.prefix(while: { !$0.isNewline }).prefix(40))
                    edits = store.voiceEdits([Proposal(kind: .task, title: title, note: title == raw ? "" : raw)])
                }
            }
        }
    }
}

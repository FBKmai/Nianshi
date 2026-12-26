import SwiftUI

struct RecordActions: View {
    @EnvironmentObject var store: Notebook
    let item: Record
    let close: () -> Void
    var body: some View {
        Button(item.favorite ? "取消收藏" : "收藏", systemImage: item.favorite ? "star.slash" : "star") {
            item.favorite.toggle(); store.persist()
        }
        Button(item.kind == .task ? "转为灵感" : "转为待办", systemImage: item.kind == .task ? "lightbulb" : "checklist") {
            store.convert(item)
        }
        if !item.isDone {
            Menu("延期", systemImage: "clock.arrow.circlepath") {
                Button("延后一天") { store.postpone(item, days: 1) }
                Button("延后一周") { store.postpone(item, days: 7) }
            }
        }
        Button("归档并停止提醒", systemImage: "archivebox") { store.archive(item); close() }
    }
}

struct CollectionView: View {
    @EnvironmentObject var store: Notebook
    let archive: Bool
    var body: some View {
        let filtered = store.records.filter { $0.deletedAt == nil && (archive ? $0.archivedAt != nil : $0.favorite) }
        List {
            ForEach(filtered) { record in
                if record.archivedAt != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(record.title).font(.headline)
                        if !record.note.isEmpty { Text(record.note) }
                        Button("从归档恢复") { store.archive(record) }.buttonStyle(.borderless)
                    }
                } else { NavigationLink(record.title) { SavedDetail(item: record) } }
            }
        }.navigationTitle(archive ? "归档" : "我的收藏").overlay {
            if filtered.isEmpty { ContentUnavailableView(archive ? "没有归档记录" : "还没有收藏", systemImage: archive ? "archivebox" : "star") }
        }
    }
}
private struct SavedDetail: View {
    @Environment(\.dismiss) private var dismiss
    let item: Record
    var body: some View { RecordDetail(record: item, close: { dismiss() }) }
}

struct BreakdownPanel: View {
    let record: Record
    @EnvironmentObject var store: Notebook
    @State private var asking = false
    @State private var busy = false
    @State private var errorText: String?
    @State private var results: [String] = []
    @State private var job: Task<Void, Never>?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if busy {
                ProgressView("拆解步骤中…")
                Button("取消") { job?.cancel(); busy = false }
            } else if results.isEmpty {
                Button("AI 拆解步骤", systemImage: "sparkles") { asking = true }
            } else {
                Text("建议步骤").font(.headline)
                ForEach(results.indices, id: \.self) { i in Text("\(i+1). " + results[i]) }
                Button("加入清单") {
                    let fresh = results.filter { !record.subtasks.contains($0) }
                    record.subtasks.append(contentsOf: fresh)
                    if store.persist() { results = [] }
                }.buttonStyle(.borderedProminent)
                Button("放弃建议") { results = [] }
            }
            if let errorText { Text(errorText).font(.callout).foregroundStyle(.secondary) }
        }.confirmationDialog("只将标题和正文发送给当前 AI 服务，生成的步骤需手动加入清单。", isPresented: $asking, titleVisibility: .visible) {
            Button("生成步骤") { generate() }
        }.onDisappear { job?.cancel(); busy = false }
    }
    private func generate() {
        guard store.ai.isConfigured else { errorText = "请先在设置中配置 AI 服务与默认模型。"; return }
        busy = true; errorText = nil
        let title = record.title, note = record.note
        job = Task { @MainActor in
            defer { if !Task.isCancelled { busy = false } }
            do {
                let steps = try await store.ai.breakDown(title: title, note: note)
                if !Task.isCancelled {
                    results = steps.filter { !record.subtasks.contains($0) }
                    if results.isEmpty { errorText = "没有新的步骤。补充具体目标后可以再试。" }
                }
            } catch { if !Task.isCancelled { errorText = error.localizedDescription } }
        }
    }
}

import SwiftUI

struct EditBuffer: Identifiable {
    var value: Proposal
    var checked: Set<Int> = []
    var link: Bool
    var id: UUID { value.id }
    var prepared: Proposal {
        var copy = value
        copy.title = copy.cleanedTitle
        copy.tags = copy.tags.filter { !$0.isEmpty }
        copy.subtasks = copy.subtasks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if copy.due == nil { copy.hasTime = false; copy.reminderMinutes = nil }
        return copy
    }
    var savedChecks: [Int] {
        let keys = value.subtasks.indices.filter { !value.subtasks[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return keys.indices.filter { checked.contains(keys[$0]) }
    }
    mutating func drop(_ index: Int) {
        value.subtasks.remove(at: index)
        checked = Set(checked.subtracting([index]).map { $0 > index ? $0-1 : $0 })
    }
}

struct EntryFields: View {
    @Binding var edit: EditBuffer
    @ObservedObject var calendar: CalendarSync
    @Environment(\.dynamicTypeSize) var size
    @State private var tagInput = ""
    private var date: Binding<Date> {
        Binding(get: { edit.value.due ?? .now }, set: { edit.value.due = $0 })
    }
    private var showDate: Binding<Bool> {
        Binding(get: { edit.value.due != nil }, set: { enabled in
            edit.value.due = enabled ? Calendar.current.date(byAdding: .hour, value: 1, to: .now) : nil
            edit.value.hasTime = enabled
            edit.link = enabled && calendar.isEnabled
            edit.value.reminderMinutes = calendar.defaultReminderMinutes
        })
    }
    var body: some View {
        Section {
            Picker("分类", selection: $edit.value.kind) {
                ForEach(EntryKind.allCases, id: \.self) { kind in Text(kind.label).tag(kind) }
            }.pickerStyle(.segmented)
            TextField("标题", text: $edit.value.title, axis: .vertical).font(.headline).accessibilityIdentifier("titleField")
            TextField("补充内容", text: $edit.value.note, axis: .vertical).lineLimit(3...12)
        }
        Section {
            Toggle("设置截止日期", isOn: showDate).accessibilityIdentifier("dateToggle")
            if edit.value.due != nil {
                DatePicker("日期", selection: date, displayedComponents: .date)
                Toggle("指定时间", isOn: $edit.value.hasTime)
                if edit.value.hasTime { DatePicker("时间", selection: date, displayedComponents: .hourAndMinute) }
                if calendar.isEnabled || edit.link {
                    Toggle("写入苹果日历", isOn: $edit.link)
                    if edit.link {
                        Picker("提醒", selection: $edit.value.reminderMinutes) {
                            Text("无提醒").tag(nil as Int?)
                            ForEach(Array(Set([0, 5, 15, 30, 60, 1440] + [edit.value.reminderMinutes].compactMap { $0 })).sorted(), id: \.self) { v in
                                Text(reminderName(v)).tag(Optional(v))
                            }
                        }
                        if !edit.value.hasTime && edit.value.reminderMinutes != nil { Text("全天日程的提醒以当天零点为基准。想在白天收到提醒，请指定时间。").font(.footnote).foregroundStyle(.secondary) }
                        if !calendar.canUpdate { Text("仅添加模式无法修改或取消已写入的日程。").font(.footnote).foregroundStyle(.secondary) }
                    }
                } else {
                    NavigationLink("开启日历提醒") { CalendarSettingsView(sync: calendar) }
                }
            }
        } header: { Text("期限与提醒") }
        Section("清单") {
            ForEach(edit.value.subtasks.indices, id: \.self) { index in
                HStack {
                    Button {
                        if edit.checked.contains(index) { edit.checked.remove(index) } else { edit.checked.insert(index) }
                    } label: { Image(systemName: edit.checked.contains(index) ? "checkmark.circle.fill" : "circle").font(.title3) }
                        .buttonStyle(.borderless).accessibilityLabel("切换完成状态")
                    TextField("清单内容", text: binding(for: index), axis: .vertical)
                    Button { edit.drop(index) } label: { Image(systemName: "minus.circle").foregroundStyle(.red) }
                        .buttonStyle(.borderless).accessibilityLabel("移除子项")
                }
            }
            Button("添加子项", systemImage: "plus") { edit.value.subtasks.append("") }
        }
        Section("标签") {
            TextField("用空格或逗号分隔", text: $tagInput, axis: .vertical)
                .onAppear { tagInput = edit.value.tags.joined(separator: " ") }
                .onChange(of: tagInput) { _, value in
                    edit.value.tags = value.split(whereSeparator: { $0.isWhitespace || ",，#".contains($0) }).map(String.init)
                }
        }
    }
    private func binding(for i: Int) -> Binding<String> {
        Binding(get: { edit.value.subtasks.indices.contains(i) ? edit.value.subtasks[i] : "" },
                set: { if edit.value.subtasks.indices.contains(i) { edit.value.subtasks[i] = $0 } })
    }
    private func reminderName(_ v: Int) -> String {
        switch v {
        case 0: return "准时"
        case 60: return "提前 1 小时"
        case 1440: return "提前 1 天"
        default: return "提前 \(v) 分钟"
        }
    }
}

struct Editor: View {
    @EnvironmentObject var store: Notebook
    @Environment(\.dismiss) var dismiss
    let item: Record?
    let source: String
    @State private var edit: EditBuffer
    @State private var failed = false
    init(item: Record? = nil, new: Proposal = Proposal(kind: .task, title: ""), source: String = "", link: Bool = false) {
        self.item = item; self.source = source
        _edit = State(initialValue: EditBuffer(value: item?.proposal ?? new, checked: Set(item?.checked ?? []), link: item?.wantsCalendar ?? link))
    }
    var body: some View {
        NavigationStack {
            Form { EntryFields(edit: $edit, calendar: store.calendar) }
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle(item == nil ? "新建记录" : "编辑记录").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { save() }.disabled(edit.value.cleanedTitle.isEmpty).accessibilityIdentifier("saveItem")
                    }
                }.alert("保存失败，请重试", isPresented: $failed) { Button("好") {} }
        }.interactiveDismissDisabled(!edit.value.cleanedTitle.isEmpty)
    }
    func save() {
        if let item {
            item.apply(edit.prepared, link: edit.link, checks: edit.savedChecks)
            store.commit(item)
            if store.error != nil { failed = true; return }
        } else {
            guard store.insert([edit.prepared], source: source, links: [edit.link], clearDraft: !source.isEmpty,
                               checks: [edit.savedChecks]) else { failed = true; return }
        }
        dismiss()
    }
}

struct RecordDetail: View {
    let record: Record
    let close: () -> Void
    @EnvironmentObject private var store: Notebook
    @State private var edit = false
    @State private var confirmDelete = false
    @State private var unlink = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label(record.kind.label, systemImage: record.kind.symbol).font(.subheadline.bold()).foregroundStyle(record.kind == .task ? Ink.blue : Ink.violet)
                    Spacer()
                    Button("编辑", systemImage: "pencil") { edit = true }.buttonStyle(.bordered)
                    Menu {
                        Button(record.pinned ? "取消置顶" : "置顶", systemImage: "pin") { record.pinned.toggle(); store.persist() }
                        if record.kind == .idea {
                            Button("转为待办", systemImage: "checklist") { record.rawKind = "task"; store.persist() }
                        }
                        Button("移到回收站", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    } label: { Image(systemName: "ellipsis").circleTool() }
                }
                if record.due != nil && !record.isDone { Hero(record: record) }
                else { Text(record.title).font(.title.bold()).fixedSize(horizontal: false, vertical: true) }
                if !record.note.isEmpty { Text(record.note).textSelection(.enabled).lineSpacing(4).surface() }
                if !record.subtasks.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("清单  \(record.checked.count)/\(record.subtasks.count)").font(.headline)
                        ForEach(record.subtasks.indices, id: \.self) { index in
                            let done = record.checked.contains(index)
                            Button {
                                if done { record.checked.removeAll { $0 == index } } else { record.checked.append(index) }
                                store.persist()
                            } label: {
                                Label(record.subtasks[index], systemImage: done ? "checkmark.circle.fill" : "circle")
                                    .strikethrough(done).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    }.surface()
                }
                if !record.tags.isEmpty { Text(record.tags.map { "#" + $0 }.joined(separator: "  ")).foregroundStyle(.secondary) }
                if !record.original.isEmpty {
                    DisclosureGroup("原始记录") { Text(record.original).foregroundStyle(.secondary).textSelection(.enabled).padding(.top, 8) }.surface()
                }
                if let reason = record.syncError {
                    VStack(alignment: .leading, spacing: 12) {
                        Label(reason, systemImage: "calendar.badge.exclamationmark").font(.callout)
                        Button("重新同步") { store.sync(record) }
                        Button("解除关联", role: .destructive) { unlink = true }
                    }.surface()
                } else if record.calendarID != nil {
                    Label("已添加到苹果日历", systemImage: "calendar.badge.checkmark").font(.subheadline).foregroundStyle(.secondary)
                }
                Button { store.toggle(record) } label: {
                    Label(record.isDone ? "恢复未完成" : (record.kind == .idea ? "标记已实施" : "标记完成"), systemImage: record.isDone ? "arrow.uturn.backward" : "checkmark")
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                Text("创建于 " + Deadline.label(record.created, timed: true, relative: false)).font(.caption).foregroundStyle(.secondary)
            }.padding(18).frame(maxWidth: 680)
        }.background(Ink.paper).sheet(isPresented: $edit) { Editor(item: record) }
            .confirmationDialog("移到回收站？", isPresented: $confirmDelete) {
                Button("移到回收站", role: .destructive) { store.trash(record); close() }
            }.confirmationDialog("仅断开念时与日历的关联，不删除原日程。", isPresented: $unlink, titleVisibility: .visible) {
                Button("解除关联", role: .destructive) { store.forgetLink(record) }
            }
    }
}

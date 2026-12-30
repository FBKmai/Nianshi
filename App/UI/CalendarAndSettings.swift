import SwiftUI

struct MonthGrid: View {
    @Binding var date: Date
    let entries: [Record]
    private var calendar: Calendar { Calendar.current }
    private var start: Date { calendar.dateInterval(of: .month, for: date)?.start ?? date }
    private var offset: Int { (calendar.component(.weekday, from: start) + 5) % 7 }
    private var count: Int { calendar.range(of: .day, in: .month, for: date)?.count ?? 30 }
    var body: some View {
        let marked = Set(entries.compactMap { item -> Int? in
            guard !item.isDone, let date = item.due else { return nil }
            return CivilDay.key(date)
        })
        VStack(spacing: 9) {
            HStack {
                arrow(-1)
                Spacer()
                Button { date = .now } label: {
                    Text(date.formatted(.dateTime.year().month().locale(Locale(identifier: "zh_CN"))))
                        .font(.headline).foregroundStyle(.primary)
                }.accessibilityHint("返回今天").accessibilityIdentifier("monthHeading")
                Spacer(); arrow(1)
            }
            Grid(horizontalSpacing: 1, verticalSpacing: 3) {
                GridRow {
                    ForEach(Array("一二三四五六日"), id: \.self) { day in
                        Text(String(day)).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }
                }
                ForEach(0..<((count + offset + 6) / 7), id: \.self) { week in
                    GridRow {
                        ForEach(0..<7, id: \.self) { weekday in
                            let key = week * 7 + weekday - offset
                            if key >= 0 && key < count, let d = calendar.date(byAdding: .day, value: key, to: start) {
                                cell(d, number: key+1, marked: marked.contains(CivilDay.key(d)))
                            } else { Color.clear.frame(height: 1) }
                        }
                    }
                }
            }.dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }.buttonStyle(.borderless).surface(12)
    }
    private func arrow(_ step: Int) -> some View {
        Button { date = calendar.date(byAdding: .month, value: step, to: date) ?? date } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right").frame(width: 44, height: 42)
        }.accessibilityLabel(step < 0 ? "上个月" : "下个月").accessibilityIdentifier(step < 0 ? "monthBack" : "monthForward")
    }
    private func cell(_ day: Date, number: Int, marked: Bool) -> some View {
        let selected = calendar.isDate(day, inSameDayAs: date)
        return Button { date = day } label: {
            VStack(spacing: 1) {
                Text("\(number)").font(.subheadline.weight(.medium)).monospacedDigit().minimumScaleFactor(0.7)
                Circle().fill(marked ? (selected ? Color.white : Ink.violet) : .clear).frame(width: 4, height: 4)
            }.foregroundStyle(selected ? Color.white : (calendar.isDateInToday(day) ? Color.accentColor : Color.primary))
                .frame(maxWidth: .infinity, minHeight: 38).background(selected ? Ink.blue : .clear, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(Deadline.label(day, timed: false, relative: false) + (marked ? " 有待办" : ""))
    }
}

struct Preferences: View {
    @EnvironmentObject var store: Notebook
    @Environment(\.dismiss) var dismiss
    @AppStorage("endOnPause") private var endOnPause = true
    @AppStorage("reviewAll") private var review = false
    @AppStorage("hideWidgetTitle") private var hideWidgetTitle = false
    @AppStorage("appearance") private var appearance = 0
    @State private var unlink: Record?
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { AISettingsView(service: store.ai) } label: {
                        Label("AI 服务与默认模型", systemImage: "sparkles")
                    }.accessibilityIdentifier("aiSettings")
                    Toggle("App 内停顿 4 秒自动结束录音", isOn: $endOnPause)
                    Toggle("每次保存前核对", isOn: $review)
                    NavigationLink { shortcutHelp } label: { Label("语音与快捷入口", systemImage: "mic") }.accessibilityIdentifier("shortcutGuide")
                } header: { Text("智能速记") } footer: { Text("默认只在内容或日期不确定时询问。AI 仅接收速记文字；未配置时也能手动分类保存。") }
                Section {
                    NavigationLink { CalendarSettingsView(sync: store.calendar) } label: {
                        Label("日历与提醒", systemImage: "calendar")
                    }.accessibilityIdentifier("calendarSettings")
                    NavigationLink { CollectionView(archive: false) } label: { Label("我的收藏", systemImage: "star") }.accessibilityIdentifier("savedList")
                    NavigationLink { CollectionView(archive: true) } label: { Label("归档", systemImage: "archivebox") }.accessibilityIdentifier("archiveList")
                    NavigationLink { Trash() } label: { Label("回收站", systemImage: "trash") }.accessibilityIdentifier("trashList")
                    Picker("外观", selection: $appearance) {
                        Text("跟随系统").tag(0); Text("浅色").tag(1); Text("深色").tag(2)
                    }
                }
                if !store.pending.isEmpty {
                    Section("等待日历同步") {
                        ForEach(store.pending) { item in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(item.title).bold(); Text(item.syncError ?? "等待同步").foregroundStyle(.secondary)
                                HStack {
                                    Button("重试") { store.sync(item) }
                                    Spacer()
                                    Button("解除关联", role: .destructive) { unlink = item }
                                }.buttonStyle(.borderless)
                            }
                        }
                    }
                }
                Section("关于念时") {
                    Text("待办、灵感和转写草稿保存在本机，密钥保存在钥匙串。语音优先在设备上识别，必要时由 Apple 转写。开启日历后，日历服务将收到关联事项的标题与日期。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle("设置").toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
                .confirmationDialog("不再管理该日程。日历中已有的提醒仍需手动处理。", isPresented: Binding(get: { unlink != nil }, set: { if !$0 { unlink = nil } }), titleVisibility: .visible) {
                    Button("解除关联", role: .destructive) { if let unlink { store.forgetLink(unlink) } }
                }
        }
    }
    private var shortcutHelp: some View {
        List {
            WidgetAccessSection()
            Section("桌面小组件") {
                Text("优先在主屏幕添加「念时直录」，在这里切换助手和风格。需要每张卡片使用不同外观时，可添加「念时速记」并长按编辑。")
                Text("支持小号、中号、加长及超级加长卡片：小号和中号点整张卡片开始录音；加长和超级加长可同时查看并切换最近待办与灵感。权限不足只提示，不自动打开念时。")
                Text("再点一次卡片、停顿 4 秒或在实时活动中点「完成」即可结束。桌面自动结束独立于 App 内的开关。正常共享时，卡片会显示整理状态和最新分类。")
                Label("灵感 · 蓝色", systemImage: "lightbulb.fill").foregroundStyle(.blue)
                Label("待办／提醒 · 橙色", systemImage: "checklist").foregroundStyle(.orange)
                Toggle("隐藏桌面摘要", isOn: $hideWidgetTitle)
                    .onChange(of: hideWidgetTitle) { _, hidden in
                        store.hideWidgetTitle = hidden
                        store.publishWidgetChanges(snapshot: true)
                    }
                Text("桌面摘要可能显示完整短句。开启隐藏后，桌面卡片不展示标题或列表详情，仅保留状态与数量。如需核对或重试，请手动打开念时，在首页处理。")
            }
            Section("语音与隐私") {
                Text("桌面录音不占用文字草稿。已配置 AI 时仅发送本次转写文字；未配置时用本地规则初分。实时活动不展示原文。")
            }
            Section("其他入口") {
                Text("控制中心或锁屏可添加「念时 · 语音速记」控件，也可以对 Siri 说「用念时语音速记」。这些入口会打开念时的语音速记页。")
            }
        }.navigationTitle("语音与快捷入口")
    }
}

struct Trash: View {
    private enum PurgeTarget { case record(Record), voice(UUID) }
    @EnvironmentObject var store: Notebook
    @State private var purging: PurgeTarget?
    @State private var voiceFailure: String?
    var body: some View {
        let deleted = store.records.filter { $0.deletedAt != nil }
        let deletedVoice = store.trashedVoiceMemos.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
        List {
            ForEach(deleted) { item in
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.title).bold()
                    if item.pendingSync { Text("请先在设置里处理日历关联").font(.footnote).foregroundStyle(.secondary) }
                    HStack {
                        Button("恢复") { store.restore(item) }; Spacer()
                        Button("永久删除", role: .destructive) { purging = .record(item) }.disabled(item.pendingSync)
                    }.buttonStyle(.borderless)
                }
            }
            if !deletedVoice.isEmpty {
                Section("桌面语音") {
                    ForEach(deletedVoice) { memo in
                        let id = memo.id
                        VStack(alignment: .leading, spacing: 8) {
                            Text(memo.text).lineLimit(2)
                            Text(memo.reference.formatted(date: .abbreviated, time: .shortened))
                                .font(.footnote).foregroundStyle(.secondary)
                            HStack {
                                Button("恢复") { if !store.restoreVoice(id) { showVoiceFailure() } }
                                Spacer()
                                Button("永久删除", role: .destructive) { purging = .voice(id) }
                            }.buttonStyle(.borderless)
                        }
                    }
                }
            }
        }.navigationTitle("回收站").overlay {
            if deleted.isEmpty && deletedVoice.isEmpty { ContentUnavailableView("回收站为空", systemImage: "trash") }
        }
        .confirmationDialog("永久删除后无法恢复", isPresented: Binding(get: { purging != nil }, set: { if !$0 { purging = nil } }),
                            titleVisibility: .visible, presenting: purging) { target in
            Button("永久删除", role: .destructive) {
                switch target {
                case .record(let item): store.purge(item)
                case .voice(let id): if !store.purgeVoice(id) { showVoiceFailure() }
                }
            }
        }
        .alert("回收站", isPresented: Binding(get: { voiceFailure != nil }, set: { if !$0 { voiceFailure = nil } })) {
            Button("好") {}
        } message: { Text(voiceFailure ?? "") }
    }

    private func showVoiceFailure() {
        voiceFailure = store.error ?? "无法处理这笔语音，请重试。"
        store.error = nil
    }
}


import SwiftUI
import SwiftData

@main
struct NianshiApp: App {
    @State private var store: Notebook?
    @State private var failed = false
    @AppStorage("appearance") private var appearance = 0
    private let args = ProcessInfo.processInfo.arguments
    var body: some Scene {
        WindowGroup {
            Group {
                if let store {
                    mainView(store).environmentObject(store).modelContainer(store.container)
                        .preferredColorScheme(theme)
                } else if failed {
                    ContentUnavailableView {
                        Label("无法打开本地记录", systemImage: "externaldrive.badge.exclamationmark")
                    } description: { Text("请检查设备可用空间。念时不会自动清除或替换原资料。") }
                    actions: { Button("重试") { load() } }
                } else { ProgressView("正在打开念时…").task { load() } }
            }.tint(Color(uiColor: .systemBlue)).environment(\.locale, Locale(identifier: "zh_CN"))
                .onOpenURL { QuickCaptureInbox.shared.receive($0) }
        }
    }
    private var theme: ColorScheme? {
        #if DEBUG
        if args.contains("-UITest") { return args.contains("-night") ? .dark : .light }
        #endif
        return appearance == 0 ? nil : (appearance == 1 ? .light : .dark)
    }
    @ViewBuilder private func mainView(_ store: Notebook) -> some View {
        #if DEBUG
        let width = args.contains("-narrow") ? CGFloat(320) : CGFloat.infinity
        let zoom = args.contains("-largeText")
        GeometryReader { geo in
            let resize = args.contains("-windowResize") && geo.size.width < geo.size.height
            let innerWidth: CGFloat = args.contains("-portraitInner") ? 669 : (args.contains("-landscapeInner") ? 951 : width)
            let innerHeight: CGFloat = args.contains("-landscapeInner") ? 669 : (args.contains("-portraitInner") ? 951 : .infinity)
            Home().frame(maxWidth: resize ? 420 : innerWidth, maxHeight: innerHeight)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
            .transformEnvironment(\.dynamicTypeSize) { if zoom { $0 = .accessibility1 } }
        #else
        Home()
        #endif
    }
    private func load() {
        do {
            #if DEBUG
            if args.contains("-UITest") {
                store = try Notebook(preview: true, sample: args.contains("-sample"))
                return
            }
            #endif
            store = try Notebook.current()
        } catch { failed = true }
    }
}

enum Page: String, CaseIterable, Identifiable {
    case today, tasks, ideas, calendar
    var id: String { rawValue }
    var title: String {
        switch self { case .today: "今天"; case .tasks: "清单"; case .ideas: "灵感"; case .calendar: "日历" }
    }
    var icon: String {
        switch self { case .today: "sun.max"; case .tasks: "checklist"; case .ideas: "lightbulb"; case .calendar: "calendar" }
    }
}

private enum Panel: String, Identifiable {
    case new, quick, voice, widgetVoice, settings
    var id: String { rawValue }
}

private enum Order: String, CaseIterable { case deadline = "截止时间", newest = "最新创建", oldest = "最早创建", priority = "优先级" }

struct Home: View {
    @EnvironmentObject private var store: Notebook
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.scenePhase) private var phase
    @State private var page: Page = .today
    @State private var panel: Panel?
    @State private var selection: UUID?
    @State private var ideaSelection: Set<UUID>?
    @State private var trashRequest: Set<UUID>?
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var search = false
    @State private var showCompleted = false
    @State private var order: Order = .deadline
    @State private var date = Date()
    @State private var pendingRoute: URL?
    @State private var clock = MinuteClock()
    @State private var dayBoundary = 0
    @State private var lockDetailLayout: Bool?
    @State private var skipNextPageReset = false
    private var filtered: [Record] {
        let calendar = Calendar.current
        let dayInterval: DateInterval? = page == .calendar ? calendar.dateInterval(of: .day, for: date) : nil
        let matches = store.visible.filter { record in
            if search && !query.isEmpty { return record.matches(query) }
            switch page {
            case .today: return record.kind == .task || record.due != nil
            case .tasks: return record.kind == .task
            case .ideas: return record.kind == .idea
            case .calendar:
                guard let due = record.due else { return false }
                if let dayInterval { return due >= dayInterval.start && due < dayInterval.end }
                return calendar.isDate(due, inSameDayAs: date)
            }
        }
        if order == .deadline {
            return matches.map { record in
                (record, record.due.map { Deadline.at($0, timed: record.hasTime, calendar: calendar) } ?? .distantFuture)
            }.sorted { left, right in
                let (a, b) = (left.0, right.0)
                if a.pinned != b.pinned { return a.pinned }
                if left.1 != right.1 { return left.1 < right.1 }
                return a.created > b.created
            }.map { $0.0 }
        }
        return matches.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            if order == .priority && a.priority != b.priority { return a.priority > b.priority }
            return order == .oldest ? a.created < b.created : a.created > b.created
        }
    }
    private var showsClosed: Bool { showCompleted || (search && !query.isEmpty) }
    private var current: Record? { store.visible.first { $0.id == selection } }
    var body: some View {
        GeometryReader { proxy in
            let wide = lockDetailLayout ?? (proxy.size.width >= 640 && !type.isAccessibilitySize)
            let contents = filtered
            let selected = current.flatMap { item in contents.contains(where: { $0.id == item.id }) ? item : nil }
            let focus = selected ?? contents.first(where: { !$0.isDone }) ?? contents.first
            HStack(spacing: 0) {
                mainPane(wide: wide, active: wide && ideaSelection == nil ? focus?.id : nil, contents: contents)
                    .frame(width: wide ? min(430, proxy.size.width * 0.47) : proxy.size.width)
                if wide {
                    Divider()
                    if ideaSelection != nil {
                        ContentUnavailableView("在左侧选择灵感", systemImage: "checkmark.circle")
                            .frame(maxWidth: .infinity)
                    } else if let focused = focus {
                        RecordDetail(record: focused, presentation: { lockDetailLayout = $0 ? true : nil }) { selection = nil }.id(focused.id)
                            .frame(maxWidth: .infinity)
                    } else {
                        ContentUnavailableView("从左侧选取记录", systemImage: "rectangle.split.2x1").frame(maxWidth: .infinity)
                    }
                }
            }.background(Ink.paper.ignoresSafeArea())
                .sheet(isPresented: Binding(get: { !wide && ideaSelection == nil && current != nil && panel == nil }, set: { if !$0 && !wide { selection = nil } })) {
                    if let current {
                        NavigationStack {
                            RecordDetail(record: current, presentation: { lockDetailLayout = $0 ? false : nil }) { selection = nil }.id(current.id).navigationBarTitleDisplayMode(.inline)
                                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { selection = nil } } }
                        }
                    }
                }
        }
        .sheet(item: $panel, onDismiss: drain) { mode in
            switch mode {
            case .settings: Preferences()
            case .widgetVoice: WidgetVoiceSheet(session: store.widgetRecorder)
            case .voice, .quick: CaptureSheet(ai: store.ai, voice: mode == .voice)
            case .new:
                Editor(new: Proposal(kind: page == .ideas ? .idea : .task, title: "", due: page == .calendar ? date : nil,
                                     reminderMinutes: store.calendar.defaultReminderMinutes),
                       link: page == .calendar && store.calendar.isEnabled)
            }
        }
        .environment(clock)
        .onChange(of: date) { _, _ in selection = nil }
        .onChange(of: page) { _, _ in
            if skipNextPageReset { skipNextPageReset = false; return }
            selection = nil; endIdeaSelection(); search = false; query = ""; showCompleted = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in clock.refresh(); dayBoundary &+= 1 }
        .onReceive(NotificationCenter.default.publisher(for: QuickCaptureInbox.didReceive)) { _ in drain() }
        .onChange(of: phase) { _, state in if state == .active { drain(); clock.refresh(); store.retryPending(); store.refreshWidgetAccess() } }
        .onChange(of: lockDetailLayout) { _, lock in if lock == nil { drain() } }
        .onChange(of: selection) { _, id in if id == nil { drain() } }
        .onAppear { drain(); store.retryPending() }
        .task(id: phase != .background) {
            guard phase != .background else { return }
            while !Task.isCancelled {
                let current = Date()
                let mod = current.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60)
                let elapsed = mod < 0 ? mod + 60 : mod
                let wait = max(1, 60 - elapsed + 0.05)
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                clock.refresh()
            }
        }
        .alert("本地存储", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("好") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }
    private func accept(_ url: URL) {
        if let deepLink = WidgetDeepLink.parse(url) {
            if panel != nil || lockDetailLayout != nil || phase != .active { pendingRoute = url; return }
            pendingRoute = nil
            endIdeaSelection()
            search = false
            query = ""
            switch deepLink {
            case .page(let tab):
                selection = nil
                showCompleted = false
                page = tab == .todo ? .tasks : .ideas
            case .record(let id):
                guard let record = store.visible.first(where: { $0.id == id }) else { return }
                let targetPage: Page = record.kind == .idea ? .ideas : .tasks
                if page != targetPage {
                    skipNextPageReset = true
                    showCompleted = record.isDone
                    page = targetPage
                } else if record.isDone {
                    showCompleted = true
                }
                selection = record.id
            }
            return
        }
        let widget = url == WidgetVoiceRoute.url
        guard widget || (url.scheme == "nianshi" && ["text", "voice"].contains(url.host ?? "")) else { return }
        if panel == .widgetVoice || (!widget && (panel == .voice || panel == .quick)) { return }
        if panel != nil || lockDetailLayout != nil || phase != .active { pendingRoute = url; return }
        if selection != nil { pendingRoute = url; selection = nil; return }
        pendingRoute = nil; panel = widget ? .widgetVoice : (url.host == "voice" ? .voice : .quick)
    }
    private func drain() { if let url = QuickCaptureInbox.shared.takePendingURL() ?? pendingRoute { accept(url) } }
    private func mainPane(wide: Bool, active: UUID?, contents: [Record]) -> some View {
        let includeDone = showsClosed
        let scope: Set<UUID> = page == .ideas ? Set(contents.lazy.filter {
            $0.kind == .idea && (includeDone || !$0.isDone)
        }.map(\.id)) : []
        let picked = ideaSelection?.intersection(scope)
        return VStack(spacing: 4) {
            ScrollViewReader { scroll in
                List {
                    Group {
                        header.id("top")
                        if search {
                            TextField("搜索标题、内容和标签", text: $query).submitLabel(.search)
                                .focused($searchFocused).onSubmit { searchFocused = false }.surface(14)
                                .accessibilityIdentifier("searchQuery")
                        } else if page == .today && !wide {
                            TodayHeroButton(records: store.visible, open: { selection = $0 }, quickCapture: { panel = .quick })
                        } else if page == .calendar {
                            MonthGrid(date: $date, entries: store.visible).id(dayBoundary)
                        }
                        // A single visible batch scope: the voice inbox is independent
                        // of the idea list, including when searching all record types.
                        if picked == nil { WidgetMemoList().id(page) }
                        if !store.draft.text.isEmpty {
                            Button { panel = .quick } label: { Label("继续上次的速记", systemImage: "doc.text").font(.subheadline.bold()).surface(13) }
                                .accessibilityIdentifier("draft")
                        }
                        if !store.pending.isEmpty {
                            Button { panel = .settings } label: { Label("日历有 \(store.pending.count) 条待处理", systemImage: "calendar.badge.exclamationmark").font(.subheadline).foregroundStyle(.orange) }
                        }
                        rows(contents, active: active, canSelect: !scope.isEmpty, picked: picked)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 0)
                .contentMargins(.vertical, 5, for: .scrollContent)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: page) { _, _ in scroll.scrollTo("top", anchor: .top) }
            }.clipped()
            VStack(spacing: 6) {
                if !store.undoIDs.isEmpty {
                    HStack {
                        Text("已存入 \(store.undoIDs.count) 条").font(.callout); Spacer()
                        Button("撤销") { store.undoBatch() }.accessibilityIdentifier("undoBatch")
                        Button { store.clearUndo() } label: { Image(systemName: "xmark").padding(6) }.accessibilityLabel("关闭提示")
                    }.surface(12).padding(.horizontal).task(id: store.undoIDs) {
                        do { try await Task.sleep(for: .seconds(10)); store.clearUndo() } catch {}
                    }
                }
                if let picked { batchBar(picked: picked, scope: scope) } else { dock }
            }
        }.onChange(of: scope) { _, scope in
            if let ideaSelection, !ideaSelection.isSubset(of: scope) {
                self.ideaSelection = ideaSelection.intersection(scope)
            }
            if let trashRequest, !trashRequest.isSubset(of: scope) { self.trashRequest = nil }
        }
    }
    private var header: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                HeaderDate()
                Text(search ? "搜索" : page.title).font(.largeTitle.bold()).fixedSize(horizontal: false, vertical: true)
            }.accessibilityIdentifier("pageTitle")
            Spacer(minLength: 0)
            Button { search.toggle(); query = "" } label: { Image(systemName: search ? "xmark" : "magnifyingglass").circleTool() }
                .accessibilityLabel("搜索").accessibilityIdentifier("search")
            Menu {
                Button("新建记录", systemImage: "plus") { panel = .new }.accessibilityIdentifier("createItem")
                Button("文字速记", systemImage: "keyboard") { panel = .quick }.accessibilityIdentifier("quickText")
            } label: { Image(systemName: "plus").circleTool() }.accessibilityLabel("添加").accessibilityIdentifier("add")
            Button { panel = .settings } label: { Image(systemName: "gearshape").circleTool() }
                .accessibilityLabel("设置").accessibilityIdentifier("settings")
        }.buttonStyle(.plain)
    }
    @ViewBuilder private func rows(_ all: [Record], active: UUID?, canSelect: Bool, picked: Set<UUID>?) -> some View {
        let open = all.filter { !$0.isDone }
        let closed = all.filter(\.isDone).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        HStack {
            Text((search ? "搜索结果" : (page == .ideas ? "我的灵感" : (page == .calendar ? "当日事项" : "待完成"))) + "  \(open.count)").font(.headline)
            Spacer()
            if picked == nil && canSelect {
                Button("多选") {
                    searchFocused = false
                    selection = nil
                    ideaSelection = []
                }.buttonStyle(.borderless).frame(minHeight: 44).accessibilityIdentifier("batchSelectIdeas")
            }
            Menu {
                Picker("排序", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            } label: { Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44) }.accessibilityLabel("排序")
        }
        if open.isEmpty && (page != .ideas || !showsClosed || closed.isEmpty) {
            VStack(spacing: 10) {
                Image(systemName: search ? "magnifyingglass" : page.icon).font(.title).foregroundStyle(Ink.blue)
                Text(search ? "没有匹配的记录" : (page == .ideas ? "留住第一个灵感" : "暂时没有待办")).font(.headline)
                if !search { Button(page == .ideas ? "新建灵感" : "新建待办", systemImage: "plus") { panel = .new }.accessibilityIdentifier("emptyNew") }
            }.frame(maxWidth: .infinity).padding(.vertical, 14).surface()
        }
        ForEach(open) { item in row(item, active: active, picked: picked) }
        if !closed.isEmpty {
            Button { showCompleted.toggle() } label: {
                HStack { Text("已完成  \(closed.count)"); Spacer(); Image(systemName: showCompleted ? "chevron.up" : "chevron.down") }
                    .font(.headline).foregroundStyle(.secondary).frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("completed")
            if showsClosed { ForEach(closed) { item in row(item, active: active, picked: picked) } }
        }
    }
    private func row(_ item: Record, active: UUID?, picked: Set<UUID>?) -> some View {
        let batch: RecordRow.Batch? = picked.map { ids in
            item.kind == .idea ? .selectable(ids.contains(item.id)) : .unavailable
        }
        return RecordRow(item: item, active: active == item.id, batch: batch) {
            guard var ids = picked else { selection = item.id; return }
            guard item.kind == .idea else { return }
            searchFocused = false
            if !ids.insert(item.id).inserted { ids.remove(item.id) }
            ideaSelection = ids
        }
    }
    private func endIdeaSelection() {
        trashRequest = nil
        ideaSelection = nil
        searchFocused = false
    }
    private func batchBar(picked: Set<UUID>, scope: Set<UUID>) -> some View {
        let allPicked = picked == scope && !scope.isEmpty
        let stacked = type >= .xxxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("已选 \(picked.count) 条").font(.headline).accessibilityIdentifier("batchIdeaCount")
                Spacer()
                Button(action: endIdeaSelection) {
                    Text("取消").frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityIdentifier("batchCancelIdeas")
            }
            layout {
                selectAllButton(allPicked, scope: scope)
                batchTrashButton(picked).frame(maxWidth: .infinity, alignment: stacked ? .leading : .trailing)
            }
        }.surface(12).padding(.horizontal, 12).padding(.bottom, 5)
    }
    private func selectAllButton(_ allPicked: Bool, scope: Set<UUID>) -> some View {
        Button {
            searchFocused = false
            ideaSelection = allPicked ? [] : scope
        } label: {
            Text(allPicked ? "取消全选" : "全选").frame(minHeight: 44).contentShape(Rectangle())
        }.fixedSize(horizontal: type < .xxxLarge, vertical: true)
            .disabled(scope.isEmpty).accessibilityHint("仅选择当前列表中的灵感")
            .accessibilityIdentifier("batchSelectAllIdeas")
    }
    private func batchTrashButton(_ picked: Set<UUID>) -> some View {
        Button(role: .destructive) {
            searchFocused = false
            trashRequest = picked
        } label: {
            Label("移到回收站", systemImage: "trash").foregroundStyle(picked.isEmpty ? Color.secondary : .red)
                .frame(minHeight: 44).contentShape(Rectangle())
        }.fixedSize(horizontal: type < .xxxLarge, vertical: true).disabled(picked.isEmpty)
            .accessibilityIdentifier("batchTrashIdeas")
            .confirmationDialog("将 \(trashRequest?.count ?? 0) 条灵感移到回收站？",
                                isPresented: Binding(get: { trashRequest != nil }, set: { if !$0 { trashRequest = nil } }),
                                titleVisibility: .visible, presenting: trashRequest) { ids in
                Button("移到回收站", role: .destructive) {
                    if store.trashIdeas(ids) { endIdeaSelection() }
                }.accessibilityIdentifier("batchConfirmTrashIdeas")
                Button("取消", role: .cancel) {}
            } message: { _ in Text("之后可在回收站恢复。") }
    }
    private var dock: some View {
        HStack(spacing: 0) {
            tab(.today); tab(.tasks)
            Button { panel = .voice } label: {
                Image(systemName: "mic.fill").font(.system(size: 23, weight: .semibold))
                    .frame(width: 54, height: 54).foregroundStyle(.white).background(Ink.blue.gradient, in: Circle())
                    .shadow(color: Ink.blue.opacity(0.22), radius: 6, y: 4)
            }.accessibilityLabel("语音速记").accessibilityIdentifier("record")
            tab(.ideas); tab(.calendar)
        }.padding(.horizontal, 6).padding(.vertical, 8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 32))
            .shadow(color: .black.opacity(0.07), radius: 14, y: 3).padding(.horizontal, 12).padding(.bottom, 5)
            .sensoryFeedback(.selection, trigger: page)
    }
    private func tab(_ target: Page) -> some View {
        Button { page = target } label: {
            VStack(spacing: 4) {
                Image(systemName: target.icon).font(.system(size: 19, weight: .medium))
                Text(target.title).font(.caption.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }.foregroundStyle(page == target ? Color.accentColor : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }.accessibilityIdentifier("tab-" + target.rawValue).accessibilityAddTraits(page == target ? .isSelected : [])
    }
}

private struct HeaderDate: View {
    private static let zhCN = Locale(identifier: "zh_CN")
    @Environment(MinuteClock.self) private var clock: MinuteClock?

    var body: some View {
        Text((clock?.now ?? .now).formatted(.dateTime.month().day().weekday(.wide).locale(Self.zhCN)))
            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
    }
}

private struct TodayHeroButton: View {
    let records: [Record]
    let open: (UUID) -> Void
    let quickCapture: () -> Void
    @Environment(MinuteClock.self) private var clock: MinuteClock?

    private var upcoming: Record? {
        let now = clock?.now ?? .now
        let calendar = Calendar.current
        var future: (date: Date, item: Record)?
        var late: (date: Date, item: Record)?
        for item in records where !item.isDone {
            guard let due = item.due else { continue }
            let deadline = Deadline.at(due, timed: item.hasTime, calendar: calendar)
            if deadline > now {
                if deadline < (future?.date ?? .distantFuture) { future = (deadline, item) }
            } else if deadline < (late?.date ?? .distantFuture) {
                late = (deadline, item)
            }
        }
        return future?.item ?? late?.item
    }

    var body: some View {
        let target = upcoming
        Button {
            if let target { open(target.id) } else { quickCapture() }
        } label: {
            Hero(record: target)
        }.buttonStyle(.plain).accessibilityIdentifier("hero")
    }
}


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
    @State private var query = ""
    @State private var search = false
    @State private var showCompleted = false
    @State private var order: Order = .deadline
    @State private var date = Date()
    @State private var pendingRoute: URL?
    @State private var clock = Date()
    @State private var lockDetailLayout: Bool?
    private var hero: Record? {
        var future: (date: Date, item: Record)?
        var late: (date: Date, item: Record)?
        for item in store.visible where !item.isDone {
            guard let date = item.deadline else { continue }
            if date > clock {
                if date < (future?.date ?? .distantFuture) { future = (date, item) }
            } else if date < (late?.date ?? .distantFuture) { late = (date, item) }
        }
        return future?.item ?? late?.item
    }
    private var filtered: [Record] {
        store.visible.filter { record in
            if search && !query.isEmpty { return record.matches(query) }
            switch page {
            case .today: return record.kind == .task || record.due != nil
            case .tasks: return record.kind == .task
            case .ideas: return record.kind == .idea
            case .calendar: return record.due.map { Calendar.current.isDate($0, inSameDayAs: date) } ?? false
            }
        }.map { ($0, order == .deadline ? $0.deadline ?? .distantFuture : .distantFuture) }
            .sorted { left, right in
                let (a, b) = (left.0, right.0)
                if a.pinned != b.pinned { return a.pinned }
                if order == .priority && a.priority != b.priority { return a.priority > b.priority }
                if left.1 != right.1 { return left.1 < right.1 }
                return order == .oldest ? a.created < b.created : a.created > b.created
            }.map { $0.0 }
    }
    private var current: Record? { store.visible.first { $0.id == selection } }
    var body: some View {
        GeometryReader { proxy in
            let wide = lockDetailLayout ?? (proxy.size.width >= 640 && !type.isAccessibilitySize)
            let contents = filtered
            let selected = current.flatMap { item in contents.contains(where: { $0.id == item.id }) ? item : nil }
            let focus = selected ?? contents.first(where: { !$0.isDone }) ?? contents.first
            HStack(spacing: 0) {
                mainPane(wide: wide, active: wide ? focus?.id : nil, contents: contents)
                    .frame(width: wide ? min(430, proxy.size.width * 0.47) : proxy.size.width)
                if wide {
                    Divider()
                    if let focused = focus {
                        RecordDetail(record: focused, presentation: { lockDetailLayout = $0 ? true : nil }) { selection = nil }.id(focused.id)
                            .frame(maxWidth: .infinity)
                    } else {
                        ContentUnavailableView("从左侧选取记录", systemImage: "rectangle.split.2x1").frame(maxWidth: .infinity)
                    }
                }
            }.background(Ink.paper.ignoresSafeArea())
                .sheet(isPresented: Binding(get: { !wide && current != nil && panel == nil }, set: { if !$0 && !wide { selection = nil } })) {
                    if let current {
                        NavigationStack {
                            RecordDetail(record: current, presentation: { lockDetailLayout = $0 ? false : nil }) { selection = nil }.navigationBarTitleDisplayMode(.inline)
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
        .onChange(of: date) { _, _ in selection = nil }
        .onChange(of: page) { _, _ in selection = nil; search = false; query = ""; showCompleted = false }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in clock = Date() }
        .onReceive(NotificationCenter.default.publisher(for: QuickCaptureInbox.didReceive)) { _ in drain() }
        .onChange(of: phase) { _, state in if state == .active { drain(); clock = Date(); store.retryPending(); store.publishVoiceSnapshot() } }
        .onChange(of: lockDetailLayout) { _, lock in if lock == nil { drain() } }
        .onChange(of: selection) { _, id in if id == nil { drain() } }
        .onAppear { drain(); store.retryPending() }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { clock = $0 }
        .alert("本地存储", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("好") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }
    private func accept(_ url: URL) {
        let widget = url == WidgetVoiceRoute.url
        guard widget || (url.scheme == "nianshi" && ["text", "voice"].contains(url.host ?? "")) else { return }
        if panel == .widgetVoice || (!widget && (panel == .voice || panel == .quick)) { return }
        if panel != nil || lockDetailLayout != nil || phase != .active { pendingRoute = url; return }
        if selection != nil { pendingRoute = url; selection = nil; return }
        pendingRoute = nil; panel = widget ? .widgetVoice : (url.host == "voice" ? .voice : .quick)
    }
    private func drain() { if let url = QuickCaptureInbox.shared.takePendingURL() ?? pendingRoute { accept(url) } }
    private func mainPane(wide: Bool, active: UUID?, contents: [Record]) -> some View {
        VStack(spacing: 4) {
            ScrollViewReader { scroll in
                List {
                    Group {
                        header.id("top")
                        if search {
                            TextField("搜索标题、内容和标签", text: $query).submitLabel(.search).surface(14)
                        } else if page == .today && !wide {
                            let upcoming = hero
                            Button { if let upcoming { selection = upcoming.id } else { panel = .quick } } label: { Hero(record: upcoming) }
                                .buttonStyle(.plain).accessibilityIdentifier("hero")
                        } else if page == .calendar {
                            MonthGrid(date: $date, entries: store.visible)
                        }
                        WidgetMemoList()
                        if !store.draft.text.isEmpty {
                            Button { panel = .quick } label: { Label("继续上次的速记", systemImage: "doc.text").font(.subheadline.bold()).surface(13) }
                                .accessibilityIdentifier("draft")
                        }
                        if !store.pending.isEmpty {
                            Button { panel = .settings } label: { Label("日历有 \(store.pending.count) 条待处理", systemImage: "calendar.badge.exclamationmark").font(.subheadline).foregroundStyle(.orange) }
                        }
                        rows(contents, active: active)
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
                dock
            }
        }
    }
    private var header: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(clock.formatted(.dateTime.month().day().weekday(.wide).locale(Locale(identifier: "zh_CN"))))
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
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
    @ViewBuilder private func rows(_ all: [Record], active: UUID?) -> some View {
        let open = all.filter { !$0.isDone }
        let closed = all.filter(\.isDone).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        HStack {
            Text((search ? "搜索结果" : (page == .ideas ? "我的灵感" : (page == .calendar ? "当日事项" : "待完成"))) + "  \(open.count)").font(.headline)
            Spacer()
            Menu {
                Picker("排序", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            } label: { Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44) }.accessibilityLabel("排序")
        }
        if open.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: search ? "magnifyingglass" : page.icon).font(.title).foregroundStyle(Ink.blue)
                Text(search ? "没有匹配的记录" : (page == .ideas ? "留住第一个灵感" : "暂时没有待办")).font(.headline)
                if !search { Button(page == .ideas ? "新建灵感" : "新建待办", systemImage: "plus") { panel = .new }.accessibilityIdentifier("emptyNew") }
            }.frame(maxWidth: .infinity).padding(.vertical, 14).surface()
        }
        ForEach(open) { item in row(item, active: active) }
        if !closed.isEmpty {
            Button { showCompleted.toggle() } label: {
                HStack { Text("已完成  \(closed.count)"); Spacer(); Image(systemName: showCompleted ? "chevron.up" : "chevron.down") }
                    .font(.headline).foregroundStyle(.secondary).frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("completed")
            if showCompleted || (search && !query.isEmpty) { ForEach(closed) { item in row(item, active: active) } }
        }
    }
    private func row(_ item: Record, active: UUID?) -> some View {
        RecordRow(item: item, active: active == item.id) { selection = item.id }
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


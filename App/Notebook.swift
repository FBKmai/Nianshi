import SwiftUI
import SwiftData

@MainActor final class Notebook: ObservableObject {
    // An intent can launch the app without a scene. The UI needs to use the
    // same main context when the user subsequently opens the app.
    private static var live: Notebook?
    static func current() throws -> Notebook {
        if let live { return live }
        let book = try Notebook()
        live = book
        WidgetRecorder.endAbandonedActivities()
        book.refreshWidgetAccess()
        return book
    }

    let container: ModelContainer
    let calendar = CalendarSync()
    let ai: AIService
    let draft: Scratchpad
    @Published private(set) var records: [Record]
    @Published var error: String?
    @Published private(set) var undoIDs: [UUID] = []
    @Published var voiceMemos: [VoiceMemo] = []
    @Published var trashedVoiceMemos: [VoiceMemo] = []
    @Published var voiceJobs: [UUID: VoiceJob] = [:]
    lazy var widgetRecorder = WidgetRecorder(store: self)
    // One exclusive microphone state overrides the last saved result during a take.
    var widgetStatus: CaptureSnapshot?
    var voiceParserOverride: VoiceParser?
    var reviewEveryVoice: () -> Bool = { UserDefaults.standard.bool(forKey: "reviewAll") }
    var snapshotSink: ((CaptureSnapshot) -> Bool)?
    var hideWidgetTitle = false
    var lastSnapshot: CaptureSnapshot?
    var widgetFeedSink: ((WidgetFeed) -> Bool)? { didSet { usesDefaultWidgetFeedSink = false } }
    var lastWidgetFeed: WidgetFeed?
    var usesDefaultWidgetFeedSink = false
    private var working: Set<UUID> = []
    private var dirty: Set<UUID> = []
    private var context: ModelContext { container.mainContext }
    private let saveChanges: (ModelContext) throws -> Void

    init(preview: Bool = false, sample: Bool = false, databaseURL: URL? = nil,
         ai: AIService? = nil,
         saveChanges: @escaping (ModelContext) throws -> Void = { try $0.save() }) throws {
        self.saveChanges = saveChanges
        // App Groups must not move the existing SwiftData store out of the
        // private app container or share the database with the extension.
        let config = databaseURL.map { ModelConfiguration(url: $0) }
            ?? ModelConfiguration(isStoredInMemoryOnly: preview, groupContainer: .none)
        let db = try ModelContainer(for: Record.self, Scratchpad.self, VoiceMemo.self, configurations: config)
        container = db
        if let ai {
            self.ai = ai
        } else {
            #if DEBUG
            self.ai = preview ? (ScenarioTransport.makeService() ?? AIService()) : AIService()
            #else
            self.ai = AIService()
            #endif
        }
        let context = db.mainContext
        context.autosaveEnabled = false
        if let existing = try context.fetch(FetchDescriptor<Scratchpad>()).first {
            draft = existing
        } else {
            let scratch = Scratchpad(); context.insert(scratch); draft = scratch
        }
        #if DEBUG
        if sample && preview {
            let now = Date()
            let examples = [
                Proposal(kind: .task, title: "把设计稿发给小林", note: "附上新版图标和配色方案。", due: now.addingTimeInterval(9332), hasTime: true, subtasks: ["整理文件", "发送邮件"], tags: ["设计"]),
                Proposal(kind: .task, title: "给阳台的薄荷浇水", due: now.addingTimeInterval(86400)),
                Proposal(kind: .task, title: "整理旅行照片，选一张喜欢的印成明信片寄给远方的朋友", due: now.addingTimeInterval(259200)),
                Proposal(kind: .idea, title: "收藏一座城市的声音", note: "录下清晨的车站、雨落在屋檐的声音，做一张能听的地图。", tags: ["声音", "旅行"]),
                Proposal(kind: .idea, title: "会呼吸的桌面小灯", note: "让灯光随着音乐缓缓起伏。", due: now.addingTimeInterval(604800)),
                Proposal(kind: .task, title: "买一束洋甘菊")
            ]
            for (index, p) in examples.enumerated() {
                let record = Record(p)
                if index == 0 { record.checked = [0] }
                if index == 5 { record.completedAt = now }
                context.insert(record)
            }
        }
        if preview && ProcessInfo.processInfo.arguments.contains("-batchIdeas") {
            for (kind, title) in [(EntryKind.idea, "Sketch A"), (.idea, "Sketch B"),
                                  (.idea, "Outdoor idea"), (.task, "Sketch task")] {
                context.insert(Record(Proposal(kind: kind, title: title)))
            }
            let completed = Record(Proposal(kind: .idea, title: "Completed idea"))
            completed.completedAt = .now
            context.insert(completed)
        }
        if preview && ProcessInfo.processInfo.arguments.contains("-many") {
            for i in 1...500 {
                let name = i == 1 ? "一个需要跨行显示的长标题 · ProjectMaterialAndPrototypeRevisionsForTheNextSession" : "时间胶囊 · 记录 \(i)"
                let due = Date().addingTimeInterval(Double(i-2)*86400)
                let item = Record(Proposal(kind: .task, title: name, due: due, hasTime: true))
                if i == 5 { item.archivedAt = .now }
                if i == 6 { item.favorite = true }
                if i == 7 { item.deletedAt = .now }
                context.insert(item)
            }
        }
        if preview, let original = ProcessInfo.processInfo.environment["NS_SCENARIO_TEXT"] {
            draft.text = original; draft.reference = Date()
        }
        #endif
        try context.save()
        records = try context.fetch(FetchDescriptor<Record>(sortBy: [SortDescriptor(\Record.created, order: .reverse)]))
        let memos = try context.fetch(FetchDescriptor<VoiceMemo>(sortBy: [SortDescriptor(\VoiceMemo.reference, order: .reverse)]))
        voiceMemos = memos.filter { $0.deletedAt == nil }
        trashedVoiceMemos = memos.filter { $0.deletedAt != nil }
        if !preview && databaseURL == nil {
            hideWidgetTitle = UserDefaults.standard.bool(forKey: "hideWidgetTitle")
            snapshotSink = Self.writeVoiceSnapshot
            widgetFeedSink = { Self.writeWidgetFeed($0) }
            usesDefaultWidgetFeedSink = true
        }
    }

    var visible: [Record] { records.filter { $0.deletedAt == nil && $0.archivedAt == nil } }
    var pending: [Record] { records.filter { $0.pendingSync || $0.syncError != nil } }

    @discardableResult func persist() -> Bool {
        do { try saveChanges(context); return true }
        catch {
            context.rollback()
            self.error = "本机保存失败，请检查剩余空间，再试一次。"
            return false
        }
    }
    @discardableResult func updateDraft(_ text: String, reference: Date? = nil) -> Bool {
        if let reference { draft.reference = reference }
        draft.text = text; return persist()
    }

    @discardableResult func insert(_ proposals: [Proposal], source: String, links: [Bool],
                                   clearDraft: Bool = false, allowUndo: Bool = false, checks: [[Int]] = [],
                                   voiceMemo: VoiceMemo? = nil) -> Bool {
        guard !proposals.isEmpty, !proposals.contains(where: { $0.cleanedTitle.isEmpty }) else { return false }
        // Do not upsert a second copy if a sheet or a retry commits the same batch twice.
        let keys = Set(proposals.map(\.id))
        guard keys.count == proposals.count, !records.contains(where: { keys.contains($0.id) }) else { return false }
        if clearDraft && draft.text.trimmingCharacters(in: .whitespacesAndNewlines) != source { return false }
        if let voiceMemo {
            guard !clearDraft, voiceMemos.contains(where: { $0 === voiceMemo }), voiceMemo.text == source else { return false }
        }
        let additions = proposals.enumerated().map { i, p in
            let item = Record(p, source: source, link: links.indices.contains(i) && links[i])
            if clearDraft { item.sourceDate = draft.reference }
            if let voiceMemo {
                item.sourceDate = voiceMemo.reference; item.widgetBatch = voiceMemo.id; item.widgetOrder = i
            }
            if checks.indices.contains(i) { item.checked = checks[i] }
            return item
        }
        for record in additions { context.insert(record) }
        if clearDraft { draft.text = "" }
        if let voiceMemo { context.delete(voiceMemo) }
        guard persist() else { return false }
        if let voiceMemo { voiceMemos.removeAll { $0 === voiceMemo } }
        records.insert(contentsOf: additions, at: 0)
        publishWidgetChanges(snapshot: voiceMemo != nil)
        if allowUndo { undoIDs = additions.map(\.id) }
        additions.filter(\.shouldLink).forEach { sync($0) }
        return true
    }

    func undoBatch() {
        let items = visible.filter { undoIDs.contains($0.id) }
        guard let first = items.first else { clearUndo(); return }
        // Keep widget voice transcripts isolated from the in-app Scratchpad.
        if !items.contains(where: { $0.widgetBatch != nil }), draft.text.isEmpty {
            draft.text = first.original
            draft.reference = first.sourceDate ?? first.created
        }
        let now = Date()
        for item in items {
            item.deletedAt = now
            prepareCalendarSync(item)
        }
        if persist() {
            clearUndo()
            publishWidgetChanges(snapshot: true)
            items.filter(\.pendingSync).forEach { sync($0) }
        }
    }
    func clearUndo() { undoIDs = [] }

    func toggle(_ item: Record) {
        item.completedAt = item.isDone ? nil : Date()
        commit(item)
    }
    func archive(_ item: Record) { item.archivedAt = item.archivedAt == nil ? Date() : nil; commit(item) }
    func convert(_ item: Record) {
        item.rawKind = (item.kind == .idea ? EntryKind.task : EntryKind.idea).rawValue
        if persist() { publishWidgetChanges(snapshot: item.widgetBatch != nil) }
    }
    func postpone(_ item: Record, days: Int) {
        var draft = item.proposal
        let old = draft.due ?? Date()
        let calendar = Calendar.current
        let anchor = max(calendar.startOfDay(for: old), calendar.startOfDay(for: Date()))
        let target = calendar.date(byAdding: .day, value: days, to: anchor) ?? anchor
        let parts = calendar.dateComponents([.hour, .minute], from: old)
        draft.due = calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: target)
        item.apply(draft, link: item.due == nil ? self.calendar.isEnabled : item.wantsCalendar, checks: item.checked)
        commit(item)
    }
    func trash(_ item: Record) { item.deletedAt = Date(); commit(item) }
    @discardableResult func trashIdeas(_ ids: Set<UUID>) -> Bool {
        guard !ids.isEmpty else { return false }
        let items = visible.filter { $0.kind == .idea && ids.contains($0.id) }
        guard !items.isEmpty else { return false }
        let now = Date()
        for item in items {
            item.deletedAt = now
            prepareCalendarSync(item)
        }
        // Publish and schedule system calendar work only after the whole batch saves.
        guard persist() else { return false }
        publishWidgetChanges(snapshot: items.contains(where: { $0.widgetBatch != nil }))
        items.filter(\.pendingSync).forEach { sync($0) }
        return true
    }
    func restore(_ item: Record) { item.deletedAt = nil; commit(item) }
    func purge(_ item: Record) {
        guard item.deletedAt != nil, !item.pendingSync, !working.contains(item.id), item.calendarID == nil else { return }
        let keep = records.filter { $0 !== item }; context.delete(item)
        if persist() { records = keep; publishWidgetFeed() }
    }
    private func prepareCalendarSync(_ item: Record) {
        item.pendingSync = item.shouldLink || item.calendarID != nil || working.contains(item.id)
        if !item.pendingSync { item.syncError = nil }
    }
    @discardableResult func commit(_ item: Record) -> Bool {
        prepareCalendarSync(item)
        guard persist() else { return false }
        publishWidgetChanges(snapshot: item.widgetBatch != nil)
        if item.pendingSync { sync(item) }
        return true
    }
    func retryPending() {
        guard calendar.isEnabled else { return }
        for record in pending where record.syncError == nil { sync(record) }
    }
    func forgetLink(_ item: Record) {
        guard !working.contains(item.id) else { return }
        item.wantsCalendar = false; item.calendarID = nil; item.syncError = nil; item.pendingSync = false
        if persist() { publishWidgetFeed() }
    }

    // Serialize writes per record. Edits arriving during a permission prompt or an
    // EventKit write use the just-returned identifier, never a second new event.
    func sync(_ item: Record) {
        let key = item.id
        guard working.insert(key).inserted else { dirty.insert(key); return }
        Task { @MainActor in
            defer { working.remove(key) }
            repeat {
                dirty.remove(key)
                do {
                    if !calendar.isEnabled && (item.shouldLink || item.calendarID != nil) {
                        item.syncError = "日历联动已关闭，请开启后重试，或解除关联。"
                        persist(); return
                    }
                    if item.shouldLink, let due = item.due {
                        item.calendarID = try await calendar.upsert(id: key, eventID: item.calendarID,
                            title: item.title, due: due, hasTime: item.hasTime, reminderMinutes: item.reminderMinutes,
                            secondReminderMinutes: item.secondReminderMinutes)
                    } else if let event = item.calendarID {
                        try await calendar.remove(id: key, eventID: event); item.calendarID = nil
                    }
                    item.syncError = nil; item.pendingSync = dirty.contains(key)
                } catch { item.syncError = error.localizedDescription; item.pendingSync = true }
                guard persist() else { return }
                publishWidgetFeed()
            } while dirty.contains(key)
        }
    }
}


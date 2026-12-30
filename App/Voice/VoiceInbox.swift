import SwiftData
import UIKit
import WidgetKit

/// A finite system grace period, not a promise of uninterrupted background time.
@MainActor final class BackgroundLease {
    private var id = UIBackgroundTaskIdentifier.invalid

    func begin(_ name: String, onExpiration: @escaping @MainActor () -> Void) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            guard let self, self.id != .invalid else { return }
            onExpiration()
            self.end()
        }
    }

    func end() {
        guard id != .invalid else { return }
        let old = id; id = .invalid
        UIApplication.shared.endBackgroundTask(old)
    }
}

@MainActor final class VoiceJob {
    let started: Date
    init(started: Date) { self.started = started }
    let lease = BackgroundLease()
    var task: Task<Void, Never>?
}

extension Notebook {
    typealias VoiceParser = @MainActor (String, Date) async throws -> [Proposal]
    var processingVoiceIDs: Set<UUID> { Set(voiceJobs.keys) }

    // Until submission the partial is only in the database, not actionable in
    // the running UI. A cold launch restores it as an interrupted recording.
    func checkpointVoice(_ text: String, reference: Date, previous: VoiceMemo?) -> VoiceMemo? {
        guard !text.isEmpty, previous?.text != text else { return previous }
        let memo = previous ?? VoiceMemo(text: text, reference: reference)
        memo.text = text
        memo.problem = "上次录音中断，请核对转写。"
        if previous == nil { container.mainContext.insert(memo) }
        return persist() ? memo : previous
    }

    /// Commit a take *before* starting a request. A terminated process leaves
    /// a recoverable memo, never a request that resends itself on next launch.
    @discardableResult
    func enqueueVoice(_ text: String, reference: Date, problem: String? = nil,
                      checkpoint: VoiceMemo? = nil) -> VoiceMemo? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let memo = checkpoint ?? VoiceMemo(text: text, reference: reference)
        memo.text = text
        memo.problem = problem
        if checkpoint == nil { container.mainContext.insert(memo) }
        guard persist() else {
            if let checkpoint { voiceMemos.insert(checkpoint, at: 0) }
            return nil
        }
        voiceMemos.insert(memo, at: 0)
        if problem == nil { retryVoice(memo) }
        else { publishVoiceSnapshot() }
        return memo
    }

    func retryVoice(_ memo: VoiceMemo) {
        guard voiceMemos.contains(where: { $0 === memo }), voiceJobs[memo.id] == nil else { return }
        // Keep the same timestamp as the final transcription while classification is pending.
        let processing = widgetStatus.flatMap { $0.phase == .processing ? $0.date : nil }
        let job = VoiceJob(started: processing ?? Date())
        let id = memo.id, parser = voiceParserOverride
        voiceJobs[id] = job
        job.lease.begin("念时 · 整理桌面语音") { [weak self] in self?.expireVoice(id) }
        publishVoiceSnapshot()
        job.task = Task { @MainActor in
            defer {
                if voiceJobs[id] === job { voiceJobs[id] = nil; publishVoiceSnapshot() }
                job.lease.end()
            }
            guard !Task.isCancelled, voiceJobs[id] === job else { return }
            do {
                let proposals: [Proposal]
                if let parser { proposals = try await parser(memo.text, memo.reference) }
                else if let provider = ai.configuration.activeProvider, !provider.baseURL.isEmpty, !provider.defaultModel.isEmpty {
                    // A locked Keychain isn't the same as an unconfigured service.
                    proposals = try await ai.parse(memo.text, now: memo.reference)
                }
                else { proposals = [LocalVoiceClassifier.classify(memo.text)].compactMap { $0 } }
                // A canceled request can still produce a late successful response.
                guard !Task.isCancelled, voiceJobs[id] === job else { return }
                guard !proposals.isEmpty else { throw AIError.invalidProposals }
                let review = reviewEveryVoice() || proposals.contains {
                    $0.requiresConfirmation(at: .now) || ($0.reminderMinutes != nil && !calendar.isEnabled)
                }
                if review {
                    memo.suggestionData = try JSONEncoder().encode(proposals)
                    memo.problem = nil
                    persist()
                } else {
                    _ = commitVoice(memo, edits: voiceEdits(proposals))
                }
            } catch {
                guard !Task.isCancelled, voiceJobs[id] === job else { return }
                keepForReview(memo, problem: "AI 整理未完成。")
            }
        }
    }

    func expireVoice(_ id: UUID) {
        guard let job = voiceJobs.removeValue(forKey: id) else { return }
        job.task?.cancel()
        if let memo = voiceMemos.first(where: { $0.id == id }) {
            keepForReview(memo, problem: "后台时间已用完。")
        }
        publishVoiceSnapshot()
        job.lease.end()
    }

    // Only a complete, submitted take is eligible. On provider failure keep
    // the original, offer a local category, and never auto-commit or schedule it.
    private func keepForReview(_ memo: VoiceMemo, problem: String) {
        if memo.suggestions.isEmpty, var local = LocalVoiceClassifier.classify(memo.text) {
            local.needsReview = true
            memo.suggestionData = try? JSONEncoder().encode([local])
        }
        memo.problem = problem + "原文已保留，请核对分类或重试。"
        persist()
    }

    func voiceEdits(_ proposals: [Proposal]) -> [EditBuffer] {
        proposals.map { proposal in
            var value = proposal
            if value.due != nil && value.reminderMinutes == nil { value.reminderMinutes = calendar.defaultReminderMinutes }
            return EditBuffer(value: value, link: value.due != nil && calendar.isEnabled)
        }
    }

    func saveVoice(_ memo: VoiceMemo, edits: [EditBuffer]) -> Bool {
        guard voiceMemos.contains(where: { $0 === memo }), voiceJobs[memo.id] == nil else { return false }
        return commitVoice(memo, edits: edits)
    }

    private func commitVoice(_ memo: VoiceMemo, edits: [EditBuffer]) -> Bool {
        // Insertion and removal from the inbox share one SwiftData transaction.
        insert(edits.map(\.prepared), source: memo.text, links: edits.map(\.link), allowUndo: true,
               checks: edits.map(\.savedChecks), voiceMemo: memo)
    }

    func discardVoice(_ memo: VoiceMemo) -> Bool {
        guard voiceMemos.contains(where: { $0 === memo }), voiceJobs[memo.id] == nil else { return false }
        container.mainContext.delete(memo)
        guard persist() else { return false }
        voiceMemos.removeAll { $0 === memo }
        publishVoiceSnapshot()
        return true
    }

    @discardableResult func trashVoice(_ ids: Set<UUID>) -> Bool {
        guard !ids.isEmpty else { return false }
        let memos = voiceMemos.filter { ids.contains($0.id) && voiceJobs[$0.id] == nil }
        guard !memos.isEmpty else { return false }
        let now = Date()
        for memo in memos { memo.deletedAt = now }
        guard persist() else { return false }
        let moved = Set(memos.map(\.id))
        voiceMemos.removeAll { moved.contains($0.id) }
        trashedVoiceMemos.append(contentsOf: memos)
        publishVoiceSnapshot()
        return true
    }

    @discardableResult func restoreVoice(_ id: UUID) -> Bool {
        guard let memo = trashedVoiceMemos.first(where: { $0.id == id }) else { return false }
        memo.deletedAt = nil
        guard persist() else { return false }
        trashedVoiceMemos.removeAll { $0.id == id }
        voiceMemos = (voiceMemos + [memo]).sorted { $0.reference > $1.reference }
        publishVoiceSnapshot()
        return true
    }

    @discardableResult func purgeVoice(_ id: UUID) -> Bool {
        guard let memo = trashedVoiceMemos.first(where: { $0.id == id }) else { return false }
        container.mainContext.delete(memo)
        guard persist() else { return false }
        trashedVoiceMemos.removeAll { $0 === memo }
        return true
    }

    // Choose by *recording* time, not by the order in which network calls
    // complete. Recompute after an edit, conversion, undo or deletion, too.
    func voiceSnapshot() -> CaptureSnapshot {
        if let widgetStatus { return widgetStatus }
        let entries = records.filter { $0.widgetBatch != nil && $0.deletedAt == nil && $0.archivedAt == nil }
        let latest = entries.max { ($0.sourceDate ?? $0.created) < ($1.sourceDate ?? $1.created) }
        if let memo = voiceMemos.max(by: { $0.reference < $1.reference }),
           memo.reference >= (latest?.sourceDate ?? .distantPast) {
            if let job = voiceJobs[memo.id] { return CaptureSnapshot(phase: .processing, date: job.started) }
            let suggestions = memo.suggestions
            guard let item = suggestions.first else { return CaptureSnapshot(phase: .failed, date: memo.reference) }
            return CaptureSnapshot(phase: .review, category: Self.category(for: item),
                                   title: hideWidgetTitle ? "" : item.cleanedTitle, count: suggestions.count, date: memo.reference)
        }
        guard let latest else { return .empty }
        let batch = entries.filter { $0.widgetBatch == latest.widgetBatch }
        let item = batch.min { ($0.widgetOrder ?? 0) < ($1.widgetOrder ?? 0) } ?? latest
        return CaptureSnapshot(phase: .result, category: Self.category(for: item.proposal),
                               title: hideWidgetTitle ? "" : item.title, count: batch.count, date: item.sourceDate ?? item.created)
    }

    // This describes the intent, not a promise that the calendar has synced.
    private static func category(for item: Proposal) -> CaptureSnapshot.Category {
        if item.kind == .idea { return .idea }
        if item.reminderMinutes != nil || item.secondReminderMinutes != nil ||
            (item.needsReview && item.cleanedTitle.contains("提醒我")) {
            return .reminder
        }
        return .task
    }

    func refreshWidgetAccess(forceReload: Bool = false) {
        if forceReload { lastSnapshot = nil }
        if WidgetRecorder.hasWidgetAccess {
            if widgetStatus?.phase == .setup { widgetStatus = nil }
        } else if widgetStatus == nil || widgetStatus?.phase == .failed {
            widgetStatus = CaptureSnapshot(phase: .setup, date: .distantPast)
        }
        publishVoiceSnapshot()
        if forceReload { Self.reloadCaptureCards() }
    }

    func publishVoiceSnapshot(retry: Bool = true) {
        let snapshot = voiceSnapshot()
        guard snapshot != lastSnapshot else { return }
        guard snapshotSink?(snapshot) != false else {
            // Recompute rather than replay a stale title after a newer deletion.
            lastSnapshot = nil
            if retry {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    self?.publishVoiceSnapshot(retry: false)
                }
            }
            return
        }
        lastSnapshot = snapshot
    }

    static func writeVoiceSnapshot(_ snapshot: CaptureSnapshot) -> Bool {
        guard CaptureSnapshotStore.isAvailable else { return false }
        if CaptureSnapshotStore.storedSnapshot == snapshot { return true }
        guard CaptureSnapshotStore.write(snapshot) else { return false }
        reloadCaptureCards()
        return true
    }

    private static func reloadCaptureCards() {
        WidgetCenter.shared.reloadTimelines(ofKind: CaptureSnapshotStore.directKind)
        WidgetCenter.shared.reloadTimelines(ofKind: CaptureSnapshotStore.widgetKind)
    }
}

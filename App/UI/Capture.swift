import SwiftUI

struct CaptureSheet: View {
    @EnvironmentObject private var store: Notebook
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var ai: AIService
    let voice: Bool
    @AppStorage("reviewAll") private var reviewAll = false
    @AppStorage("endOnPause") private var endOnPause = true
    @State private var silence: Task<Void, Never>?
    @StateObject private var recorder = VoiceRecorder()
    @State private var text = ""
    @State private var prefix = ""
    @State private var message: String?
    @State private var initialized = false
    @State private var busy = false
    @State private var confirmClear = false
    @State private var finishing = false
    @State private var listening = false
    @State private var voiceUsesAI = false
    @State private var reviews: [EditBuffer] = []
    @State private var ready: [EditBuffer] = []
    @State private var task: Task<Void, Never>?
    @FocusState private var typing: Bool
    private var cleaned: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var inFlight: Bool { busy || finishing || recorder.isStarting || recorder.isRecording }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: typing ? 12 : 20) {
                    if !typing {
                    Text(recorder.isRecording ? "正在听…" : (busy ? "正在整理…" : "说说你的想法"))
                        .font(.title.bold()).multilineTextAlignment(.center)
                    waves.accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("例如：周五下班前交方案。还有一个点子，做一张可以听的旅行地图。", text: $text, axis: .vertical)
                            .lineLimit(5...16).focused($typing).disabled(inFlight).accessibilityIdentifier("captureText")
                        if !cleaned.isEmpty && !inFlight {
                            HStack {
                                Label("本机草稿", systemImage: "checkmark").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("清空", role: .destructive) { confirmClear = true }.font(.callout)
                            }
                        }
                    }.surface(18)
                    if let problem = message ?? recorder.errorMessage {
                        Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.orange)
                    }
                    if busy {
                        ProgressView("已保存原文，正在整理…")
                        Button("停止整理，保留草稿") { task?.cancel(); busy = false; message = "已停止整理，原文保存在本机。" }
                    }
                    else {
                        Button {
                            if recorder.isRecording { finishVoice() } else { startVoice() }
                        } label: {
                            Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill").font(.title)
                                .foregroundStyle(.white).frame(width: 74, height: 74)
                                .background(recorder.isRecording ? Color.red : Ink.blue, in: Circle())
                        }.disabled(recorder.isStarting || finishing).accessibilityLabel(recorder.isRecording ? "结束录音" : "开始录音")
                            .accessibilityIdentifier("voiceToggle")
                        Text(voiceHint).multilineTextAlignment(.center).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if !inFlight {
                        if ai.isConfigured {
                            Button { organize() } label: {
                                Label("AI 整理", systemImage: "sparkles").frame(maxWidth: .infinity).padding(.vertical, 6)
                            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).disabled(cleaned.isEmpty).accessibilityIdentifier("organize")
                            Text("仅将文字发送至当前供应商 · \(ai.currentModel)").font(.footnote).foregroundStyle(.secondary)
                        } else {
                            NavigationLink { AISettingsView(service: ai) } label: { Label("配置 AI 与默认模型", systemImage: "slider.horizontal.3") }
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack { manualButtons }
                            VStack { manualButtons }
                        }.buttonStyle(.bordered).disabled(cleaned.isEmpty)
                    }
                }.padding(20).frame(maxWidth: 610).frame(maxWidth: .infinity)
            }.scrollDismissesKeyboard(.interactively).background(Ink.paper)
                .navigationTitle("速记").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { close() } }
                    ToolbarItem(placement: .confirmationAction) {
                        if typing { Button("收起键盘") { typing = false }.accessibilityIdentifier("hideKeyboard") }
                    }
                }
                .alert("清空这份草稿？", isPresented: $confirmClear) {
                    Button("清空", role: .destructive) { text = ""; store.updateDraft("") }
                    Button("取消", role: .cancel) {}
                }
                .sheet(isPresented: Binding(get: { !reviews.isEmpty }, set: { if !$0 { reviews = [] } })) {
                    ReviewSheet(edits: reviews, ready: ready, source: cleaned) { reviews = []; dismiss() }
                }
        }.interactiveDismissDisabled(inFlight || store.error != nil)
            .onAppear {
                guard !initialized else { return }
                initialized = true; text = store.draft.text
                if voice && text.isEmpty { startVoice() }
                else if voice { message = "上次的草稿还在。请先保存，或点麦克风继续补充。" }
                else { typing = true }
            }
            .onChange(of: text) { old, new in
                guard initialized, !busy, store.draft.text != new else { return }
                store.updateDraft(new, reference: old.isEmpty ? Date() : nil)
            }
            .onChange(of: recorder.transcript) { _, value in
                guard listening && !value.isEmpty else { return }
                text = prefix + value
                watchPause()
            }
            .onChange(of: recorder.isRecording) { _, active in
                if !active && listening && !finishing { finishVoice() }
            }
            .onDisappear { silence?.cancel(); silence = nil; task?.cancel(); recorder.cancel() }
    }
    @ViewBuilder private var manualButtons: some View {
        ForEach(EntryKind.allCases, id: \.self) { kind in
            Button("存为\(kind.label)", systemImage: kind.symbol) {
                let raw = cleaned
                let headline = String(raw.prefix(while: { !$0.isNewline }).prefix(40))
                ready = []
                reviews = [EditBuffer(value: Proposal(kind: kind, title: headline, note: headline == raw ? "" : raw), link: false)]
            }.accessibilityIdentifier("manual-" + kind.rawValue)
        }
    }
    private var voiceHint: String {
        if recorder.isStarting { return "正在准备麦克风…" }
        if finishing { return "正在完成转写…" }
        if recorder.isRecording && endOnPause { return "停顿 4 秒自动结束，也可轻点停止" }
        if recorder.isRecording { return voiceUsesAI ? "轻点结束，自动交给 AI 整理" : "轻点结束，保留转写文字" }
        return "轻点麦克风说话，也可以直接打字"
    }
    private var waves: some View {
        Canvas { ctx, size in
            for i in 0..<39 {
                let amplitude = recorder.isRecording && !reduceMotion ? max(recorder.level, 0.08) : 0.12
                let bar = 4.0 + amplitude * 48 * abs(sin(Double(i)*2.31)) * sin(Double(i) * .pi / 39)
                let rect = CGRect(x: size.width*(CGFloat(i)+0.5)/39 - 1.5, y: (size.height-bar)/2, width: 3, height: bar)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(Ink.blue.opacity(0.75)))
            }
        }.frame(maxWidth: 300).frame(height: 56)
    }
    private func watchPause() {
        guard endOnPause && !finishing && silence == nil else { return }
        let automatic = endOnPause
        let initialTranscript = recorder.transcript
        let initialLevel = recorder.level
        silence = Task { @MainActor in
            let clock = ContinuousClock()
            let start = clock.now
            var timer = WidgetPauseTimer(automatic: automatic)
            _ = timer.shouldFinish(elapsed: .zero, transcript: initialTranscript, level: initialLevel)
            while !Task.isCancelled && recorder.isRecording && !finishing {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard !Task.isCancelled && recorder.isRecording && !finishing else { return }
                if timer.shouldFinish(elapsed: start.duration(to: clock.now), transcript: recorder.transcript, level: recorder.level) {
                    finishVoice()
                    return
                }
            }
            if !Task.isCancelled { silence = nil }
        }
    }
    private func startVoice() {
        silence?.cancel(); silence = nil
        voiceUsesAI = ai.isConfigured
        typing = false; message = nil; prefix = cleaned.isEmpty ? "" : cleaned + "\n"; listening = true
        task = Task { await recorder.start() }
    }
    private func finishVoice() {
        guard !finishing else { return }
        silence?.cancel(); silence = nil; finishing = true
        task = Task { @MainActor in
            let final = await recorder.finish()
            guard !Task.isCancelled else { return }
            listening = false; finishing = false
            guard !final.isEmpty else { message = recorder.errorMessage ?? "没有听清，请再试一次。"; return }
            text = prefix + final
            guard store.updateDraft(text, reference: store.draft.text.isEmpty ? Date() : nil) else { message = "无法保存草稿，请复制原文备份。"; return }
            if voiceUsesAI && ai.isConfigured && recorder.errorMessage == nil { organize() }
        }
    }
    private func organize() {
        guard !cleaned.isEmpty && !busy else { return }
        guard store.draft.text == text || store.updateDraft(text) else { message = "本机存储失败，请复制原文备份。"; return }
        typing = false; message = nil; busy = true
        let raw = cleaned, reference = store.draft.reference
        task = Task { @MainActor in
            defer { if !Task.isCancelled { busy = false } }
            do {
                let parsed = try await ai.parse(raw, now: reference)
                try Task.checkCancellation()
                guard !parsed.isEmpty else { message = "没有提取出事项，请补充内容。"; return }
                let edits = store.voiceEdits(parsed)
                let now = Date()
                let checkIDs = Set(parsed.filter { reviewAll || $0.requiresConfirmation(at: now) || ($0.reminderMinutes != nil && !store.calendar.isEnabled) }.map(\.id))
                if !checkIDs.isEmpty {
                    ready = edits.filter { !checkIDs.contains($0.id) }
                    reviews = edits.filter { checkIDs.contains($0.id) }
                }
                else if store.insert(edits.map(\.prepared), source: raw, links: edits.map(\.link), clearDraft: true, allowUndo: true) { dismiss() }
                else { message = "保存失败，原文仍在草稿中。" }
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }
    private func close() {
        silence?.cancel(); silence = nil; task?.cancel(); listening = false
        if !recorder.transcript.isEmpty && recorder.isRecording { text = prefix + recorder.transcript }
        recorder.cancel()
        if store.updateDraft(text) { dismiss() } else { message = "无法保存草稿，请复制原文备份。" }
    }
}

struct ReviewSheet: View {
    @State var edits: [EditBuffer]
    let ready: [EditBuffer]
    let source: String
    let saved: () -> Void
    @EnvironmentObject private var store: Notebook
    @Environment(\.dismiss) var dismiss
    @State private var failed = false
    var body: some View {
        NavigationStack {
            Form {
                if !ready.isEmpty {
                    DisclosureGroup("另有 \(ready.count) 条已整理，将一起保存") {
                        ForEach(ready) { item in Label(item.value.title, systemImage: item.value.kind.symbol) }
                    }
                }
                ForEach($edits) { $edit in
                    if edit.value.requiresConfirmation(at: .now) {
                        Text("请核对这条记录的分类和时间。").foregroundStyle(.orange)
                    }
                    EntryFields(edit: $edit, calendar: store.calendar)
                    if edits.count > 1 {
                        Button("移除此条", role: .destructive) { let id = edit.id; edits.removeAll { $0.id == id } }
                    }
                }
            }.navigationTitle("核对记录 · \(edits.count)").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("返回") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            let batch = ready + edits
                            if store.insert(batch.map(\.prepared), source: source, links: batch.map(\.link), clearDraft: true,
                                            allowUndo: true, checks: batch.map(\.savedChecks)) { saved() }
                            else { failed = true }
                        }.disabled(edits.contains { $0.value.cleanedTitle.isEmpty }).accessibilityIdentifier("saveBatch")
                    }
                }.alert("无法保存，请稍后重试", isPresented: $failed) { Button("好") {} }
        }
    }
}


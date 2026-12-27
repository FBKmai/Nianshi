import SwiftUI

/// Foreground fallback for first-time permissions, disabled Live Activities and
/// older systems. We only wait for the transcript to be saved, never for AI.
struct WidgetVoiceSheet: View {
    @ObservedObject var session: WidgetRecorder
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @Environment(\.openURL) private var openURL
    @State private var appeared = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    switch session.phase {
                    case .idle, .starting:
                        ProgressView("正在准备麦克风…")
                    case .listening:
                        Text("正在听…").font(.title.bold())
                        WidgetTranscript(input: session.input)
                        Button { session.finish() } label: {
                            Image(systemName: "stop.fill").font(.title)
                                .frame(width: 78, height: 78).foregroundStyle(.white).background(Color.red, in: Circle())
                        }.accessibilityLabel("完成录音").accessibilityIdentifier("widgetFinish")
                        Text("说完轻点停止，即可回到桌面。")
                    case .finishing, .submitted:
                        ProgressView("正在保存转写，可返回桌面…")
                    case .failure(let problem):
                        Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                        WidgetTranscript(input: session.input)
                        Button("再次录音") { Task { await session.startInApp() } }.buttonStyle(.borderedProminent)
                        Button("打开系统设置") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                    if !CaptureSnapshotStore.isAvailable {
                        Text("当前签名无法共享桌面摘要。录音仍会存入念时。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }.multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity)
            }.background(Ink.paper).navigationTitle("桌面语音速记").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(session.phase == .listening ? "取消录音" : "关闭") { session.cancel(); dismiss() }
                    }
                }
        }
        .interactiveDismissDisabled(session.phase == .listening || session.phase == .starting)
        .task {
            guard !appeared else { return }
            appeared = true
            await session.startInApp()
        }
        .onChange(of: scene) { _, new in if new == .background { session.finish() } }
        .onChange(of: session.phase) { _, phase in if phase == .submitted { dismiss() } }
    }
}

private struct WidgetTranscript: View {
    @ObservedObject var input: VoiceRecorder
    var body: some View {
        if !input.transcript.isEmpty {
            Text(input.transcript).textSelection(.enabled).surface(16)
        }
    }
}

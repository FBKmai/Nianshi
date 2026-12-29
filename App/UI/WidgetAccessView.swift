import ActivityKit
import AVFoundation
import Foundation
import Speech
import SwiftUI
import UIKit
import WidgetKit

@MainActor
struct WidgetAccessSection: View {
    @EnvironmentObject private var store: Notebook
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var status = Status()
    @State private var isRequesting = false
    @State private var installed = "查询中…"
    @State private var appearance = CaptureSnapshotStore.appearance()
    @State private var styleFailed = false
    @AppStorage(WidgetTapReport.key) private var lastTap = "尚未收到"

    private var isInteractiveRun: Bool {
        let process = ProcessInfo.processInfo
        return process.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1"
            && !process.arguments.contains("-UITest")
    }

    var body: some View {
        Section {
            LabeledContent("麦克风", value: status.microphoneLabel)
            LabeledContent("语音识别", value: status.speechLabel)
            LabeledContent("实时活动", value: status.liveActivities ? "已开启" : "未开启")
            LabeledContent("App Group（本端）", value: status.appGroup ? "可用" : "不可用")
            LabeledContent("系统已添加", value: installed)
            LabeledContent("最近桌面点击", value: lastTap)
            if status.appGroup {
                LabeledContent("本端共享卡片", value: status.snapshotReadable ? "已读到数据" : "未读到数据")
                LabeledContent("直录卡片回执", value: Status.report(status.direct))
                LabeledContent("速记卡片回执", value: Status.report(status.configurable))
                if let date = status.extensionTap?.date {
                    LabeledContent("上次误投到扩展", value: date.formatted(date: .abbreviated, time: .standard))
                }
                Button("重新同步桌面卡片") {
                    refresh(forceReload: true)
                }.disabled(!isInteractiveRun || isRequesting)
            }

            if status.canRequest {
                Button(isRequesting ? "正在申请…" : "申请麦克风与语音识别权限", action: requestPermissions)
                    .disabled(!isInteractiveRun || isRequesting || scenePhase != .active)
            }
            if status.needsSettings {
                Button("打开系统设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .disabled(isRequesting)
            }
        } header: {
            Text("桌面录音权限")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("首次使用前，请允许麦克风和语音识别，并确认实时活动已开启。申请权限不会开始录音。")
                if !status.appGroup {
                    Text("当前签名不支持桌面回显。请给念时和小组件签入相同的 App Group。仍可点卡片录音和结束，结果保存在念时。")
                } else if status.direct == nil && status.configurable == nil {
                    Text("灰色卡片一直不变？移除旧卡，重新添加「念时直录」，返回桌面后再检查回执。回执只表示组件运行，不代表已开麦。")
                }
            }
        }
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active, !isRequesting { refresh() }
        }

        if status.appGroup {
            Section {
                Picker("桌面助手", selection: $appearance.assistant) {
                    Text("Bridget").tag(CaptureAssistant.bridget)
                    Text("阿芙").tag(CaptureAssistant.alf)
                    Text("挽昼").tag(CaptureAssistant.wanzhou)
                }
                Picker("卡片风格", selection: $appearance.style) {
                    Text("荧光街头").tag(CaptureStyle.street)
                    Text("红黑剪纸").tag(CaptureStyle.paper)
                }
                if styleFailed { Text("未能保存直录外观，请检查共享权限。").foregroundStyle(.red) }
            } header: {
                Text("念时直录 · 外观")
            } footer: {
                Text("同时更新所有「念时直录」卡片。「念时速记」仍在桌面长按单独编辑。")
            }
            .disabled(!isInteractiveRun)
            .onChange(of: appearance) { _, value in
                guard isInteractiveRun else { return }
                styleFailed = !CaptureSnapshotStore.saveAppearance(value)
                if !styleFailed { WidgetCenter.shared.reloadTimelines(ofKind: CaptureSnapshotStore.directKind) }
            }
        }
    }

    private func refresh(forceReload: Bool = false) {
        if isInteractiveRun { store.refreshWidgetAccess(forceReload: forceReload) }
        status = Status()
        guard isInteractiveRun else { return }
        WidgetCenter.shared.getCurrentConfigurations { result in
            let message: String
            switch result {
            case .failure: message = "查询失败"
            case .success(let cards):
                let direct = cards.filter { $0.kind == CaptureSnapshotStore.directKind }.count
                let custom = cards.filter { $0.kind == CaptureSnapshotStore.widgetKind }.count
                message = "直录 \(direct) · 速记 \(custom)"
            }
            Task { @MainActor in
                installed = message
                status = Status()
            }
        }
    }

    private func requestPermissions() {
        guard isInteractiveRun, scenePhase == .active, !isRequesting else { return }
        isRequesting = true
        Task { @MainActor in
            defer {
                isRequesting = false
                refresh()
            }
            guard UIApplication.shared.applicationState != .background else { return }
            if AVAudioApplication.shared.recordPermission == .undetermined {
                _ = await AVAudioApplication.requestRecordPermission()
            }
            if UIApplication.shared.applicationState != .background,
               SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    SFSpeechRecognizer.requestAuthorization { @Sendable _ in continuation.resume() }
                }
            }
        }
    }

    private struct Status {
        let microphone = AVAudioApplication.shared.recordPermission
        let speech = SFSpeechRecognizer.authorizationStatus()
        let liveActivities = ActivityAuthorizationInfo().areActivitiesEnabled
        let appGroup = CaptureSnapshotStore.isAvailable
        let snapshotReadable = CaptureSnapshotStore.storedSnapshot != nil
        let direct = CaptureSnapshotStore.receipt(.direct)
        let configurable = CaptureSnapshotStore.receipt(.configurable)
        let extensionTap = CaptureSnapshotStore.receipt(.extensionTap)

        static func report(_ receipt: CaptureSnapshotStore.Receipt?) -> String {
            guard let receipt else { return "暂无回执" }
            let state = receipt.readSnapshot ? "已读" : "已运行，未读到数据"
            return state + " · " + receipt.date.formatted(date: .omitted, time: .standard)
        }

        var canRequest: Bool { microphone == .undetermined || speech == .notDetermined }
        var needsSettings: Bool { microphone == .denied || speech == .denied || !liveActivities }

        var microphoneLabel: String {
            switch microphone {
            case .undetermined: "未申请"
            case .denied: "已拒绝"
            case .granted: "已允许"
            @unknown default: "未知"
            }
        }

        var speechLabel: String {
            switch speech {
            case .notDetermined: "未申请"
            case .denied: "已拒绝"
            case .restricted: "受系统限制"
            case .authorized: "已允许"
            @unknown default: "未知"
            }
        }
    }
}

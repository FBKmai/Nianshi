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
    @State private var installation = Installation.querying
    @State private var installationQueryID = UUID()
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
            diagnosticRow("系统已添加", value: installation.label)
            diagnosticRow("最近桌面点击", value: lastTap)
            if status.appGroup {
                LabeledContent("本端共享卡片", value: status.snapshotReadable ? "已读到数据" : "未读到数据")
                diagnosticRow("直录卡片回执", value: receiptReport(status.direct, count: installation.directCount))
                diagnosticRow("速记卡片回执", value: receiptReport(status.configurable, count: installation.configurableCount))
                if let date = status.extensionTap?.date {
                    diagnosticRow("上次误投到扩展", value: date.formatted(date: .abbreviated, time: .standard))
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
                } else if (installation.directCount ?? 0) > 0 && status.direct == nil
                            || (installation.configurableCount ?? 0) > 0 && status.configurable == nil {
                    Text("已添加的卡片一直没有回执？可移除后重新添加对应卡片，返回桌面后再检查。回执只表示组件运行，不代表已开麦。")
                }
            }
        }
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active, !isRequesting { refresh() }
        }

        if status.appGroup {
            Section {
                NavigationLink {
                    AssistantGallery(selection: $appearance.assistant)
                } label: {
                    HStack {
                        Text("桌面助手")
                        Spacer()
                        Text(appearance.assistant.card.id + " · " + appearance.assistant.card.name)
                            .foregroundStyle(.secondary)
                    }
                }
                Picker("卡片风格", selection: $appearance.style) {
                    Text("原画配色").tag(CaptureStyle.street)
                    Text("高对比文字").tag(CaptureStyle.paper)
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

    private func diagnosticRow(_ title: LocalizedStringKey, value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).fixedSize()
                Spacer(minLength: 12)
                Text(value).foregroundStyle(.secondary).fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(value).foregroundStyle(.secondary)
            }
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func receiptReport(_ receipt: CaptureSnapshotStore.Receipt?, count: Int?) -> String {
        if count == 0 { return "未添加" }
        if count == nil {
            guard let receipt else { return "添加状态未知" }
            return "添加状态未知 · 上次回执：" + Status.report(receipt)
        }
        return Status.report(receipt)
    }

    private func refresh(forceReload: Bool = false) {
        if isInteractiveRun { store.refreshWidgetAccess(forceReload: forceReload) }
        status = Status()
        guard isInteractiveRun else { return }
        let queryID = UUID()
        installationQueryID = queryID
        installation = .querying
        WidgetCenter.shared.getCurrentConfigurations { result in
            let installation: Installation
            switch result {
            case .failure: installation = .failed
            case .success(let cards):
                let direct = cards.filter { $0.kind == CaptureSnapshotStore.directKind }.count
                let configurable = cards.filter { $0.kind == CaptureSnapshotStore.widgetKind }.count
                installation = .known(direct: direct, configurable: configurable)
            }
            Task { @MainActor in
                guard installationQueryID == queryID else { return }
                self.installation = installation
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

    private enum Installation {
        case querying, failed
        case known(direct: Int, configurable: Int)

        var label: String {
            switch self {
            case .querying: "查询中…"
            case .failed: "查询失败"
            case let .known(direct, configurable): "直录 \(direct) · 速记 \(configurable)"
            }
        }

        var directCount: Int? {
            if case let .known(direct, _) = self { return direct }
            return nil
        }

        var configurableCount: Int? {
            if case let .known(_, configurable) = self { return configurable }
            return nil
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

private struct AssistantGallery: View {
    @Binding var selection: CaptureAssistant
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                group("人物海报", city: false)
                group("街景特别版", city: true)
            }.padding()
        }
        .navigationTitle("桌面助手")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func group(_ title: String, city: Bool) -> some View {
        let choices = CaptureAssistant.allCases.filter { ($0.card.theme == .city) == city }
        return VStack(alignment: .leading) {
            Text(title).font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 340), spacing: 12)], spacing: 16) {
                ForEach(choices, id: \.self) { assistant in
                    let card = assistant.card
                    Button {
                        selection = assistant
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            if let image = UIImage(named: card.thumbnail) {
                                Image(uiImage: image).resizable().scaledToFit().accessibilityHidden(true)
                            }
                            HStack(spacing: 4) {
                                Image(systemName: selection == assistant ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selection == assistant ? Color.accentColor : Color.secondary)
                                Text(card.id + " · " + card.name).font(.caption.weight(.semibold))
                                    .lineLimit(2).minimumScaleFactor(0.85)
                                if card.hasRecordingFrame {
                                    Image(systemName: "waveform").font(.caption).accessibilityLabel("录音时切换表情")
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(selection == assistant ? .isSelected : [])
                }
            }
        }
    }
}

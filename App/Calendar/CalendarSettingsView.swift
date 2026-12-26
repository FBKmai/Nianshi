import EventKit
import SwiftUI
import UIKit

@MainActor
struct CalendarSettingsView: View {
    @ObservedObject private var sync: CalendarSync
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var modeError: CalendarSyncError?

    init(sync: CalendarSync) {
        self.sync = sync
    }

    var body: some View {
        Form {
            Section {
                ForEach(CalendarSync.Mode.allCases) { mode in
                    modeRow(mode)
                }
                if sync.isRequestingAccess {
                    ProgressView("正在请求日历权限…")
                }
            } header: {
                Text("联动方式")
            } footer: {
                Text("新事件写入系统默认日历。切换联动方式不会补写或删除已有事件。关闭联动不会撤销系统权限。")
            }

            Section("系统权限") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(authorizationLabel)
                    if let warning = sync.authorizationWarning {
                        Text(warning.localizedDescription)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                Button("打开系统设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
            }

            Section {
                Picker("提前时间", selection: $sync.defaultReminderMinutes) {
                    Text("不提醒").tag(nil as Int?)
                    ForEach(reminderChoices, id: \.self) { minutes in
                        Text(reminderLabel(for: minutes)).tag(Optional(minutes))
                    }
                }
                .pickerStyle(.navigationLink)
            } header: {
                Text("默认日历提醒")
            } footer: {
                Text("此偏好用于新条目的第一条日历提醒。每个事件最多可设两条提醒，时间相同只保留一条。有时分的事件以开始时刻为准，全天事件以当天开始为准。更改默认值不会修改已有事件。")
            }
        }
        .navigationTitle("日历同步")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { sync.refreshAuthorization() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { sync.refreshAuthorization() }
        }
        .alert("无法切换日历联动方式", isPresented: showsModeError) {
            Button("好", role: .cancel) { modeError = nil }
        } message: {
            Text(modeError?.localizedDescription ?? "请稍后重试。")
        }
    }

    private var showsModeError: Binding<Bool> {
        Binding(get: { modeError != nil }, set: { if !$0 { modeError = nil } })
    }

    private func modeRow(_ mode: CalendarSync.Mode) -> some View {
        let selected = sync.mode == mode
        return Button {
            Task { @MainActor in
                do {
                    try await sync.setMode(mode)
                } catch let error as CalendarSyncError {
                    modeError = error
                } catch {
                    modeError = .requestFailed
                }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(modeTitle(mode))
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(modeDetail(mode))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(sync.isRequestingAccess)
    }

    private func modeTitle(_ mode: CalendarSync.Mode) -> String {
        switch mode {
        case .off: return "关闭"
        case .addOnly: return "仅添加"
        case .full: return "完整联动"
        }
    }

    private func modeDetail(_ mode: CalendarSync.Mode) -> String {
        switch mode {
        case .off: return "念时不会读写日历，已添加的事件会保留。"
        case .addOnly: return "念时只在添加新事件时写入提醒，不会读取、更新或删除已有事件。要修改事件或提醒，请打开系统日历。"
        case .full: return "需要完全访问权限。念时可添加事件，并更新或删除与念时条目关联的事件。"
        }
    }

    private var authorizationLabel: String {
        switch sync.authorization {
        case .notDetermined: return "尚未请求"
        case .restricted: return "系统限制访问"
        case .denied: return "未允许访问"
        case .writeOnly: return "允许添加事件"
        case .fullAccess: return "允许完全访问"
        default: return "权限状态未知"
        }
    }

    private var reminderChoices: [Int] {
        let choices = [0, 5, 10, 15, 30, 60, 120, 1_440]
        guard let value = sync.defaultReminderMinutes, !choices.contains(value) else { return choices }
        return (choices + [value]).sorted()
    }

    private func reminderLabel(for minutes: Int) -> String {
        switch minutes {
        case 0: return "准时"
        case 60: return "提前 1 小时"
        case 120: return "提前 2 小时"
        case 1_440: return "提前 1 天"
        default: return "提前 \(minutes) 分钟"
        }
    }
}

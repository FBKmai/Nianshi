import AppIntents

nonisolated struct NianshiAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: QuickCaptureIntent(target: .voice),
            phrases: [
                "用\(.applicationName)语音速记",
                "打开\(.applicationName)语音速记"
            ],
            shortTitle: "语音速记",
            systemImageName: "mic.fill"
        )
    }
}

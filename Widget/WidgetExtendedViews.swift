import AppIntents
import Foundation
import SwiftUI
import UIKit
import WidgetKit

// MARK: - Preview Sample Data

extension WidgetFeed {
    nonisolated static var previewSample: WidgetFeed {
        let now = Date.now
        let cal = Calendar.current
        let overdue = cal.date(byAdding: .hour, value: -3, to: now)
        let todayAfternoon = cal.date(bySettingHour: 16, minute: 30, second: 0, of: now) ?? now.addingTimeInterval(7200)
        let tomorrowMorning = cal.date(byAdding: .day, value: 1, to: cal.date(bySettingHour: 10, minute: 0, second: 0, of: now) ?? now)
        let nextWeek = cal.date(byAdding: .day, value: 3, to: now)

        let sampleTasks: [WidgetFeedItem] = [
            WidgetFeedItem(
                id: UUID(uuidString: "11111111-1111-1111-1111-111111111101")!,
                kind: .todo,
                title: "提交合同终稿给法务复核",
                due: overdue,
                hasTime: true,
                pinned: true,
                priority: 2,
                subtaskDone: 1,
                subtaskTotal: 3,
                hasCalendar: true,
                tags: ["工作", "合同"]
            ),
            WidgetFeedItem(
                id: UUID(uuidString: "11111111-1111-1111-1111-111111111102")!,
                kind: .todo,
                title: "预约本周汽车保养并核对机油型号",
                due: todayAfternoon,
                hasTime: true,
                priority: 1,
                hasCalendar: true,
                tags: ["生活"]
            ),
            WidgetFeedItem(
                id: UUID(uuidString: "11111111-1111-1111-1111-111111111103")!,
                kind: .todo,
                title: "确认新版大号小组件真机签名清单",
                due: tomorrowMorning,
                hasTime: true,
                subtaskDone: 2,
                subtaskTotal: 4,
                tags: ["念时"]
            ),
            WidgetFeedItem(
                id: UUID(uuidString: "11111111-1111-1111-1111-111111111104")!,
                kind: .todo,
                title: "周末去花市买两盆薄荷和迷迭香",
                due: nextWeek,
                hasTime: false,
                tags: ["采买"]
            ),
            WidgetFeedItem(
                id: UUID(uuidString: "11111111-1111-1111-1111-111111111105")!,
                kind: .todo,
                title: "整理桌面照片素材并备份硬盘",
                tags: ["归档"]
            ),
        ]

        let sampleIdeas: [WidgetFeedItem] = [
            WidgetFeedItem(
                id: UUID(uuidString: "22222222-2222-2222-2222-222222222201")!,
                kind: .idea,
                title: "做一张城市深夜声音地图专题页",
                notePreview: "按地铁末班车与雨夜街角收录 12 段环境白噪音",
                pinned: true,
                favorite: true,
                tags: ["声音", "创意"]
            ),
            WidgetFeedItem(
                id: UUID(uuidString: "22222222-2222-2222-2222-222222222202")!,
                kind: .idea,
                title: "给角色卡加入晴雨天动态边框纹理",
                notePreview: "仅在原画配色下轻微呼应，不影响高对比阅读",
                favorite: true,
                tags: ["视觉"]
            ),
            WidgetFeedItem(
                id: UUID(uuidString: "22222222-2222-2222-2222-222222222203")!,
                kind: .idea,
                title: "把每月复盘做成三句电台播报卡片",
                notePreview: "自动汇总本月完成数与高频灵感关键词",
                tags: ["复盘"]
            ),
            WidgetFeedItem(
                id: UUID(uuidString: "22222222-2222-2222-2222-222222222204")!,
                kind: .idea,
                title: "录一段猫打呼噜的清晨白噪音",
                notePreview: "搭配倒计时做专注背景音",
                tags: ["日常"]
            ),
            WidgetFeedItem(
                id: UUID(uuidString: "22222222-2222-2222-2222-222222222205")!,
                kind: .idea,
                title: "双屏展开态右侧增加周视图时间轴",
                notePreview: "方便一眼看清全天日程空隙",
                tags: ["iPhoneDuo"]
            ),
        ]

        return WidgetFeed(
            tasks: sampleTasks,
            ideas: sampleIdeas,
            openTaskCount: 5,
            overdueTaskCount: 1,
            openIdeaCount: 5,
            doneTodayCount: 2,
            totalTodayCount: 5,
            hidden: false,
            updatedAt: now
        )
    }
}

// MARK: - Unified 5-Theme Extended Panel Palette

struct WidgetThemePalette {
    let card: AssistantCard
    let contrast: Bool
    let fullColor: Bool

    var light: Bool { card.theme == .pop && !contrast && fullColor }
    var paper: Bool { card.theme == .paper }
    var gilt: Bool { card.theme == .gilt }
    var city: Bool { card.theme == .city }
    var accent: Color { Color(cardRGB: card.accent) }
    var ink: Color { Color(cardRGB: card.ink) }
    var fontDesign: Font.Design { gilt ? .serif : .default }

    var panelBackground: Color {
        guard fullColor else { return .clear }
        if light {
            return Color.mixed(cardRGB: card.accent, withRGB: 0xfff8f0, ratio: 0.68)
        }
        return Color.mixed(cardRGB: card.ink, withRGB: 0x090a10, ratio: 0.18)
    }

    var panelForeground: Color {
        guard fullColor else { return .primary }
        return light ? ink : Color(red: 0.96, green: 0.97, blue: 0.99)
    }

    var panelMuted: Color {
        guard fullColor else { return .secondary }
        return light ? ink.opacity(0.65) : Color(red: 0.92, green: 0.94, blue: 1.0).opacity(0.64)
    }

    var rowBackground: Color {
        guard fullColor else { return Color.primary.opacity(0.08) }
        return light ? Color.white.opacity(0.64) : Color.white.opacity(0.065)
    }

    var rowBorder: Color {
        guard fullColor else { return Color.primary.opacity(0.16) }
        if light { return ink.opacity(0.13) }
        return gilt ? accent.opacity(0.22) : Color.white.opacity(0.09)
    }

    var tabTrackBackground: Color {
        guard fullColor else { return Color.primary.opacity(0.10) }
        return light ? ink.opacity(0.10) : Color.white.opacity(0.08)
    }

    var tabTrackBorder: Color {
        guard fullColor else { return Color.primary.opacity(0.20) }
        if light { return ink.opacity(0.14) }
        return gilt ? accent.opacity(0.24) : Color.white.opacity(0.09)
    }

    var tabActiveBackground: Color {
        guard fullColor else { return Color.primary }
        if light { return ink }
        return paper ? .white : accent
    }

    var tabActiveForeground: Color {
        guard fullColor else { return Color(uiColor: .systemBackground) }
        return light ? accent : ink
    }

    var tabInactiveForeground: Color {
        guard fullColor else { return .secondary }
        return light ? ink.opacity(0.72) : Color(red: 0.92, green: 0.94, blue: 1.0).opacity(0.72)
    }

    var tabCountActiveBackground: Color {
        guard fullColor else { return Color(uiColor: .systemBackground).opacity(0.20) }
        return light ? accent.opacity(0.20) : ink.opacity(0.15)
    }

    var tagColor: Color {
        guard fullColor else { return .primary }
        return light ? Color.mixed(cardRGB: card.ink, withRGB: 0x000000, ratio: 0.10) : accent
    }

    var leadColor: Color {
        guard fullColor else { return .primary }
        return light ? ink.opacity(0.58) : Color(red: 0.92, green: 0.94, blue: 1.0).opacity(0.55)
    }

    var dueBackground: Color {
        guard fullColor else { return Color.primary.opacity(0.10) }
        return light ? ink.opacity(0.09) : Color.white.opacity(0.09)
    }

    var dueForeground: Color {
        guard fullColor else { return .primary }
        return light ? ink : Color(red: 0.93, green: 0.95, blue: 1.0).opacity(0.84)
    }

    var overdueBackground: Color {
        guard fullColor else { return Color.primary.opacity(0.14) }
        return light
            ? Color(red: 0.85, green: 0.14, blue: 0.14).opacity(0.14)
            : Color(red: 1.0, green: 0.23, blue: 0.19).opacity(0.20)
    }

    var overdueForeground: Color {
        guard fullColor else { return .primary }
        return light
            ? Color(red: 0.78, green: 0.12, blue: 0.12)
            : Color(red: 1.0, green: 0.36, blue: 0.33)
    }

    var subtaskPillBackground: Color {
        guard fullColor else { return Color.primary.opacity(0.10) }
        return light ? ink.opacity(0.10) : Color.white.opacity(0.11)
    }

    var rowCornerRadius: CGFloat {
        if paper { return 8 }
        if city { return 6 }
        return 11
    }

    var trackCornerRadius: CGFloat {
        if paper { return 7 }
        if city { return 5 }
        if card.theme == .pop { return 999 }
        return 11
    }

    var tabCornerRadius: CGFloat {
        if paper { return 5 }
        if city { return 3.5 }
        if card.theme == .pop { return 999 }
        return 8.5
    }
}

// MARK: - Large (4x4 Option A) Widget View

struct LargeCaptureWidgetView: View {
    let entry: QuickCaptureEntry
    let direct: Bool

    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.redactionReasons) private var redaction

    private var fullColor: Bool { renderingMode == .fullColor && showsBackground }
    private var contrast: Bool { entry.style == .paper }
    private var palette: WidgetThemePalette {
        WidgetThemePalette(card: entry.assistant.card, contrast: contrast, fullColor: fullColor)
    }
    private var isHidden: Bool {
        entry.feed.hidden || redaction.contains(.privacy) || redaction.contains(.placeholder)
    }
    private var items: [WidgetFeedItem] {
        entry.activeTab == .todo ? entry.feed.tasks : entry.feed.ideas
    }

    var body: some View {
        GeometryReader { geo in
            let heroHeight = min(geo.size.height * 0.445, 170)
            let maxRows = (geo.size.height - heroHeight) >= 200 ? 4 : 3
            VStack(spacing: 0) {
                CaptureHeroButton(
                    entry: entry,
                    direct: direct,
                    medium: true,
                    width: geo.size.width,
                    height: heroHeight
                )
                WidgetThemeDivider(palette: palette, axis: .horizontal)
                ZStack {
                    palette.panelBackground
                    WidgetThemeMotif(palette: palette)
                    VStack(alignment: .leading, spacing: 6) {
                        WidgetTabSwitcherBar(
                            activeTab: entry.activeTab,
                            feed: entry.feed,
                            direct: direct,
                            isHidden: isHidden,
                            openLabel: "全部",
                            largeMetrics: false,
                            palette: palette
                        )
                        if isHidden {
                            WidgetPrivacyPlaceholder(feed: entry.feed, palette: palette)
                        } else if entry.connection == .unavailable {
                            WidgetUnavailableFeedView(palette: palette)
                        } else if items.isEmpty {
                            WidgetEmptyFeedView(tab: entry.activeTab, palette: palette)
                        } else {
                            VStack(spacing: 4.5) {
                                ForEach(Array(items.prefix(maxRows))) { item in
                                    Link(destination: WidgetDeepLink.record(item.id)) {
                                        WidgetCompactFeedRow(item: item, now: entry.date, palette: palette)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .privacySensitive()
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, palette.gilt ? 14 : 11)
                    .padding(.top, 9)
                    .padding(.bottom, palette.gilt ? 13 : 11)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

// MARK: - ExtraLarge (8x4 Dual-Column) Widget View

struct ExtraLargeCaptureWidgetView: View {
    let entry: QuickCaptureEntry
    let direct: Bool

    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.redactionReasons) private var redaction

    private var fullColor: Bool { renderingMode == .fullColor && showsBackground }
    private var contrast: Bool { entry.style == .paper }
    private var palette: WidgetThemePalette {
        WidgetThemePalette(card: entry.assistant.card, contrast: contrast, fullColor: fullColor)
    }
    private var isHidden: Bool {
        entry.feed.hidden || redaction.contains(.privacy) || redaction.contains(.placeholder)
    }
    private var items: [WidgetFeedItem] {
        entry.activeTab == .todo ? entry.feed.tasks : entry.feed.ideas
    }

    var body: some View {
        GeometryReader { geo in
            let leftWidth = floor(geo.size.width * 0.495)
            // Keep exact 2.12:1 Medium artwork ratio so character framing matches Medium 1:1.
            let heroHeight = min(round(leftWidth / 2.12), geo.size.height * 0.46)
            let maxRows = geo.size.height >= 360 ? 5 : 4
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    CaptureHeroButton(
                        entry: entry,
                        direct: direct,
                        medium: true,
                        width: leftWidth,
                        height: heroHeight
                    )
                    WidgetThemeDivider(palette: palette, axis: .horizontal)
                    companionPanel
                }
                .frame(width: leftWidth, height: geo.size.height)

                WidgetThemeDivider(palette: palette, axis: .vertical)

                ZStack {
                    palette.panelBackground
                    WidgetThemeMotif(palette: palette)
                    VStack(alignment: .leading, spacing: 8) {
                        WidgetTabSwitcherBar(
                            activeTab: entry.activeTab,
                            feed: entry.feed,
                            direct: direct,
                            isHidden: isHidden,
                            openLabel: "打开念时",
                            largeMetrics: true,
                            palette: palette
                        )
                        if isHidden {
                            WidgetPrivacyPlaceholder(feed: entry.feed, palette: palette)
                        } else if entry.connection == .unavailable {
                            WidgetUnavailableFeedView(palette: palette)
                        } else if items.isEmpty {
                            WidgetEmptyFeedView(tab: entry.activeTab, palette: palette)
                        } else {
                            VStack(spacing: 6) {
                                ForEach(Array(items.prefix(maxRows))) { item in
                                    Link(destination: WidgetDeepLink.record(item.id)) {
                                        WidgetRichFeedRow(item: item, now: entry.date, palette: palette)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .privacySensitive()
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, palette.gilt ? 16 : 14)
                    .padding(.top, 12)
                    .padding(.bottom, palette.gilt ? 14 : 12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var companionPanel: some View {
        let digest = companionDigest
        return ZStack {
            palette.panelBackground
            WidgetThemeMotif(palette: palette)
            VStack(alignment: .leading, spacing: 10) {
                Link(destination: WidgetDeepLink.page(digest.target)) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(verbatim: digest.kicker)
                                .font(.system(size: 10.5, weight: .heavy, design: palette.fontDesign))
                                .foregroundStyle(palette.tagColor)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(verbatim: digest.badge)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(palette.panelMuted)
                                .lineLimit(1)
                        }
                        Text(verbatim: digest.body)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(palette.panelForeground)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .privacySensitive(digest.isSensitive)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: palette.rowCornerRadius + 2)
                            .fill(palette.rowBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: palette.rowCornerRadius + 2)
                            .stroke(palette.rowBorder, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                HStack(spacing: 7) {
                    Button(intent: SwitchWidgetFeedTabIntent(tab: .todo, direct: direct)) {
                        statTile(
                            value: "\(entry.feed.openTaskCount)",
                            label: entry.feed.overdueTaskCount > 0
                                ? "待处理 (\(entry.feed.overdueTaskCount)逾期)"
                                : "待处理",
                            highlightOverdue: entry.feed.overdueTaskCount > 0
                        )
                    }
                    .buttonStyle(.plain)

                    Button(intent: SwitchWidgetFeedTabIntent(tab: .idea, direct: direct)) {
                        statTile(
                            value: "\(entry.feed.openIdeaCount)",
                            label: "近期灵感",
                            highlightOverdue: false
                        )
                    }
                    .buttonStyle(.plain)

                    Link(destination: WidgetDeepLink.page(.todo)) {
                        statTile(
                            value: "\(entry.feed.doneTodayCount)/\(entry.feed.totalTodayCount)",
                            label: "今日完成",
                            highlightOverdue: false
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, palette.gilt ? 16 : 14)
            .padding(.top, 11)
            .padding(.bottom, palette.gilt ? 14 : 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func statTile(value: String, label: String, highlightOverdue: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .font(.system(size: 16, weight: .heavy, design: .monospaced))
                .foregroundStyle(palette.panelForeground)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(verbatim: label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(highlightOverdue ? palette.overdueForeground : palette.panelMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: palette.rowCornerRadius)
                .fill(palette.rowBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: palette.rowCornerRadius)
                .stroke(palette.rowBorder, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }

    private var companionDigest: (kicker: String, badge: String, body: String, target: WidgetFeedTab, isSensitive: Bool) {
        let state = entry.snapshot
        switch state.phase {
        case .starting:
            return ("准备录音", "准备中", "正在连接麦克风，轻点上方海报可立即取消本次录音。", entry.activeTab, false)
        case .recording:
            return ("正在收音 · 实时转写", "LIVE", "说完轻点上方海报或停顿 4 秒，自动识别并归档为待办或灵感…", entry.activeTab, false)
        case .processing:
            return ("智能分类中", "整理中", "录音已停止，正在提取标题、时间与标签并同步至桌面…", entry.activeTab, false)
        case .failed:
            return ("上次速记未完成", "重试", "轻点上方海报立即重新录音，或在念时设置检查录音权限。", entry.activeTab, false)
        case .setup:
            return ("需要语音权限", "未授权", "打开念时「设置 → 语音与快捷入口」允许麦克风与实时活动。", entry.activeTab, false)
        case .result, .review:
            let target: WidgetFeedTab = state.category == .idea ? .idea : .todo
            if isHidden {
                return ("最新速记回显", "已隐藏", "已开启桌面摘要隐藏，打开念时查看本次速记详情。", target, false)
            }
            let prefix = state.phase == .review ? "待核对速记" : "最新速记回显"
            let kindLabel: String = switch state.category {
            case .idea: "灵感"
            case .task: "待办"
            case .reminder: "提醒"
            case nil: "速记"
            }
            let summary = state.title.isEmpty
                ? (state.phase == .review ? "有待核对的语音速记，点此进入念时确认。" : "已存入念时，轻点上方海报可继续记录。")
                : "「\(state.title)」· 已归类为\(kindLabel)"
            return (prefix, state.phase == .review ? "待确认" : "已保存", summary, target, true)
        case .idle:
            if isHidden {
                return ("桌面摘要已隐藏", "隐私", "待办 \(entry.feed.openTaskCount) 条 · 灵感 \(entry.feed.openIdeaCount) 条 · 打开念时查看全文。", entry.activeTab, false)
            }
            if entry.connection == .unavailable {
                return ("未启用共享分组", "无共享", "签名缺少 App Group，仅支持点按海报录音，无法同步待办与灵感列表。", entry.activeTab, false)
            }
            if let firstTask = entry.feed.tasks.first {
                let prefix = entry.feed.overdueTaskCount > 0 ? "优先关注 · 有逾期" : "下一条待办"
                return (prefix, "\(entry.feed.openTaskCount) 条", firstTask.title, .todo, true)
            }
            if let firstIdea = entry.feed.ideas.first {
                return ("最新灵感", "\(entry.feed.openIdeaCount) 条", firstIdea.title, .idea, true)
            }
            return ("念时语音工作台", "就绪", "轻点上方海报开始说话，系统自动整理为待办、提醒或灵感。", .todo, false)
        }
    }
}

// MARK: - Shared Extended Subviews

private struct WidgetThemeDivider: View {
    let palette: WidgetThemePalette
    let axis: Axis

    var body: some View {
        let thickness: CGFloat = !palette.fullColor ? 1 : (palette.gilt ? 1 : (palette.paper || palette.city ? 2.5 : 2))
        Group {
            if !palette.fullColor {
                Color.primary.opacity(0.22)
            } else if palette.gilt {
                LinearGradient(
                    colors: [.clear, palette.accent.opacity(0.85), .clear],
                    startPoint: axis == .horizontal ? .leading : .top,
                    endPoint: axis == .horizontal ? .trailing : .bottom
                )
            } else if palette.card.theme == .street {
                LinearGradient(
                    colors: [palette.accent, palette.accent.opacity(0.35), .clear],
                    startPoint: axis == .horizontal ? .leading : .top,
                    endPoint: axis == .horizontal ? .trailing : .bottom
                )
            } else if palette.card.theme == .pop {
                palette.light ? palette.ink.opacity(0.18) : palette.accent.opacity(0.45)
            } else {
                palette.accent.opacity(0.82)
            }
        }
        .frame(
            width: axis == .vertical ? thickness : nil,
            height: axis == .horizontal ? thickness : nil
        )
    }
}

private struct WidgetThemeMotif: View {
    let palette: WidgetThemePalette

    var body: some View {
        ZStack {
            if palette.fullColor {
                RadialGradient(
                    colors: [palette.accent.opacity(palette.light ? 0.12 : 0.14), .clear],
                    center: .bottomTrailing,
                    startRadius: 8,
                    endRadius: 170
                )
                if palette.gilt {
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(palette.accent.opacity(0.30), lineWidth: 1)
                        .padding(6)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct WidgetTabSwitcherBar: View {
    let activeTab: WidgetFeedTab
    let feed: WidgetFeed
    let direct: Bool
    let isHidden: Bool
    let openLabel: String
    let largeMetrics: Bool
    let palette: WidgetThemePalette

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                tabButton(.todo, count: feed.openTaskCount)
                tabButton(.idea, count: feed.openIdeaCount)
            }
            .padding(2.5)
            .background(
                RoundedRectangle(cornerRadius: palette.trackCornerRadius)
                    .fill(palette.tabTrackBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: palette.trackCornerRadius)
                    .stroke(palette.tabTrackBorder, lineWidth: 1)
            )

            Spacer(minLength: 4)

            Link(destination: WidgetDeepLink.page(activeTab)) {
                HStack(spacing: 4) {
                    if isHidden {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(palette.fullColor ? Color.orange : Color.primary)
                    }
                    Text(verbatim: openLabel + " ↗")
                        .font(.system(size: largeMetrics ? 11 : 10.5, weight: .bold))
                        .foregroundStyle(palette.panelMuted)
                        .lineLimit(1)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "在念时中打开全部\(activeTab.label)"))
        }
    }

    private func tabButton(_ tab: WidgetFeedTab, count: Int) -> some View {
        let selected = activeTab == tab
        return Button(intent: SwitchWidgetFeedTabIntent(tab: tab, direct: direct)) {
            HStack(spacing: 4) {
                Text(verbatim: tab.label)
                    .font(.system(size: largeMetrics ? 12.5 : 11.5, weight: .heavy, design: palette.fontDesign))
                Text(verbatim: "\(count)")
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1)
                    .background(
                        Capsule()
                            .fill(selected ? palette.tabCountActiveBackground : Color.gray.opacity(0.22))
                    )
            }
            .foregroundStyle(selected ? palette.tabActiveForeground : palette.tabInactiveForeground)
            .padding(.horizontal, largeMetrics ? 11 : 9)
            .padding(.vertical, largeMetrics ? 5.5 : 4.5)
            .background(
                RoundedRectangle(cornerRadius: palette.tabCornerRadius)
                    .fill(selected ? palette.tabActiveBackground : Color.clear)
                    .shadow(
                        color: selected && palette.fullColor && palette.paper ? palette.accent : .clear,
                        radius: 0, x: 2, y: 2
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .widgetAccentable(selected)
        .accessibilityLabel(Text(verbatim: "切换到\(tab.label)，共 \(count) 条"))
    }
}

private struct WidgetCompactFeedRow: View {
    let item: WidgetFeedItem
    let now: Date
    let palette: WidgetThemePalette

    var body: some View {
        HStack(spacing: 7) {
            rowIcon
            HStack(spacing: 3.5) {
                if item.priority > 0 {
                    Text(verbatim: item.priority >= 2 ? "!!" : "!")
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(palette.overdueForeground)
                }
                if item.pinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(palette.fullColor ? Color.orange : Color.primary)
                } else if item.favorite {
                    Image(systemName: "star.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(palette.fullColor ? Color.orange : Color.primary)
                }
                Text(verbatim: item.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.panelForeground)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailingMeta
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(minHeight: 31)
        .background(
            RoundedRectangle(cornerRadius: palette.rowCornerRadius)
                .fill(palette.rowBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: palette.rowCornerRadius)
                .stroke(palette.rowBorder, lineWidth: 1)
        )
        .overlay(alignment: .leading) {
            if item.pinned {
                Capsule()
                    .fill(palette.fullColor ? palette.accent : Color.primary)
                    .frame(width: 2.5)
                    .padding(.vertical, 6)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var rowIcon: some View {
        if item.kind == .idea {
            Image(systemName: "lightbulb.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.tagColor)
                .frame(width: 16)
        } else {
            let overdue = WidgetDueLabel.isOverdue(item: item, now: now)
            Image(systemName: overdue ? "exclamationmark.circle.fill" : "circle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(overdue ? palette.overdueForeground : palette.leadColor)
                .frame(width: 16)
        }
    }

    @ViewBuilder private var trailingMeta: some View {
        if item.kind == .todo, let due = item.due {
            WidgetDueBadge(due: due, hasTime: item.hasTime, hasCalendar: item.hasCalendar, now: now, palette: palette)
        } else if item.kind == .todo, item.subtaskTotal > 0 {
            Text(verbatim: "☑ \(item.subtaskDone)/\(item.subtaskTotal)")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(palette.panelForeground)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(RoundedRectangle(cornerRadius: 4).fill(palette.subtaskPillBackground))
        } else if let tag = item.tags.first {
            Text(verbatim: "#\(tag)")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.tagColor)
                .lineLimit(1)
        } else if !item.notePreview.isEmpty {
            Text(verbatim: item.notePreview)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.panelMuted)
                .lineLimit(1)
                .frame(maxWidth: 92, alignment: .trailing)
        }
    }
}

private struct WidgetRichFeedRow: View {
    let item: WidgetFeedItem
    let now: Date
    let palette: WidgetThemePalette

    private var hasSubLine: Bool {
        item.subtaskTotal > 0 || !item.tags.isEmpty || !item.notePreview.isEmpty
    }

    var body: some View {
        HStack(spacing: 8) {
            rowIcon
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 4) {
                    if item.priority > 0 {
                        Text(verbatim: item.priority >= 2 ? "!!" : "!")
                            .font(.system(size: 10.5, weight: .black))
                            .foregroundStyle(palette.overdueForeground)
                    }
                    if item.pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(palette.fullColor ? Color.orange : Color.primary)
                    }
                    if item.favorite {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(palette.fullColor ? Color.orange : Color.primary)
                    }
                    Text(verbatim: item.title)
                        .font(.system(size: 12.8, weight: .semibold))
                        .foregroundStyle(palette.panelForeground)
                        .lineLimit(1)
                }

                if hasSubLine {
                    HStack(spacing: 6) {
                        if item.subtaskTotal > 0 {
                            Text(verbatim: "☑ \(item.subtaskDone)/\(item.subtaskTotal)")
                                .font(.system(size: 9.8, weight: .bold, design: .monospaced))
                                .foregroundStyle(palette.panelForeground)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 0.5)
                                .background(RoundedRectangle(cornerRadius: 4).fill(palette.subtaskPillBackground))
                        }
                        ForEach(Array(item.tags.prefix(2).enumerated()), id: \.offset) { _, tag in
                            Text(verbatim: "#\(tag)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(palette.tagColor)
                                .lineLimit(1)
                        }
                        if item.kind == .idea, !item.notePreview.isEmpty {
                            Text(verbatim: item.notePreview)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(palette.panelMuted)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if item.kind == .todo, let due = item.due {
                WidgetDueBadge(due: due, hasTime: item.hasTime, hasCalendar: item.hasCalendar, now: now, palette: palette)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, hasSubLine ? 7 : 9)
        .frame(minHeight: 46)
        .background(
            RoundedRectangle(cornerRadius: palette.rowCornerRadius + 1)
                .fill(palette.rowBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: palette.rowCornerRadius + 1)
                .stroke(palette.rowBorder, lineWidth: 1)
        )
        .overlay(alignment: .leading) {
            if item.pinned {
                Capsule()
                    .fill(palette.fullColor ? palette.accent : Color.primary)
                    .frame(width: 2.5)
                    .padding(.vertical, 7)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var rowIcon: some View {
        if item.kind == .idea {
            Image(systemName: "lightbulb.fill")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(palette.tagColor)
                .frame(width: 18)
        } else {
            let overdue = WidgetDueLabel.isOverdue(item: item, now: now)
            Image(systemName: overdue ? "exclamationmark.circle.fill" : "circle")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(overdue ? palette.overdueForeground : palette.leadColor)
                .frame(width: 18)
        }
    }
}

private struct WidgetDueBadge: View {
    let due: Date
    let hasTime: Bool
    let hasCalendar: Bool
    let now: Date
    let palette: WidgetThemePalette

    var body: some View {
        let overdue = WidgetDueLabel.isOverdue(due: due, hasTime: hasTime, now: now)
        let text = WidgetDueLabel.text(due: due, hasTime: hasTime, now: now, overdue: overdue)
        HStack(spacing: 3) {
            Image(systemName: hasCalendar ? "calendar.badge.checkmark" : "clock")
                .font(.system(size: 9.5, weight: .bold))
            Text(verbatim: text)
                .font(.system(size: 10, weight: .bold))
                .lineLimit(1)
        }
        .foregroundStyle(overdue ? palette.overdueForeground : palette.dueForeground)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(overdue ? palette.overdueBackground : palette.dueBackground)
        )
    }
}

private enum WidgetDueLabel {
    static func isOverdue(item: WidgetFeedItem, now: Date) -> Bool {
        guard let due = item.due else { return false }
        return isOverdue(due: due, hasTime: item.hasTime, now: now)
    }

    static func isOverdue(due: Date, hasTime: Bool, now: Date) -> Bool {
        if hasTime { return due < now }
        let cal = Calendar.current
        return cal.startOfDay(for: due) < cal.startOfDay(for: now)
    }

    static func text(due: Date, hasTime: Bool, now: Date, overdue: Bool) -> String {
        let cal = Calendar.current
        let dayPart: String
        if cal.isDate(due, inSameDayAs: now) {
            dayPart = "今天"
        } else if let tomorrow = cal.date(byAdding: .day, value: 1, to: now),
                  cal.isDate(due, inSameDayAs: tomorrow) {
            dayPart = "明天"
        } else if let yesterday = cal.date(byAdding: .day, value: -1, to: now),
                  cal.isDate(due, inSameDayAs: yesterday) {
            dayPart = "昨天"
        } else {
            let comps = cal.dateComponents([.month, .day], from: due)
            dayPart = "\(comps.month ?? 1)/\(comps.day ?? 1)"
        }

        let body: String
        if hasTime {
            let comps = cal.dateComponents([.hour, .minute], from: due)
            let hh = String(format: "%02d", comps.hour ?? 0)
            let mm = String(format: "%02d", comps.minute ?? 0)
            body = "\(dayPart) \(hh):\(mm)"
        } else {
            body = dayPart
        }
        return overdue ? "逾期 \(body)" : body
    }
}

private struct WidgetPrivacyPlaceholder: View {
    let feed: WidgetFeed
    let palette: WidgetThemePalette

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(palette.tagColor)
                .frame(width: 36, height: 36)
                .background(
                    RoundedRectangle(cornerRadius: palette.rowCornerRadius)
                        .fill(palette.rowBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: palette.rowCornerRadius)
                        .stroke(palette.rowBorder, lineWidth: 1)
                )
            Text("已开启桌面摘要隐藏")
                .font(.system(size: 12.5, weight: .bold, design: palette.fontDesign))
                .foregroundStyle(palette.panelForeground)
            Text(verbatim: "待办 \(feed.openTaskCount) 条 · 灵感 \(feed.openIdeaCount) 条")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.panelMuted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 8)
    }
}

private struct WidgetUnavailableFeedView: View {
    let palette: WidgetThemePalette

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(palette.fullColor ? Color.orange : Color.primary)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: palette.rowCornerRadius)
                        .fill(palette.rowBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: palette.rowCornerRadius)
                        .stroke(palette.rowBorder, lineWidth: 1)
                )
            Text("未启用共享分组")
                .font(.system(size: 12.5, weight: .bold, design: palette.fontDesign))
                .foregroundStyle(palette.panelForeground)
            Text("签名缺少 App Group，无法同步待办与灵感列表")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.panelMuted)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 12)
    }
}

private struct WidgetEmptyFeedView: View {
    let tab: WidgetFeedTab
    let palette: WidgetThemePalette

    var body: some View {
        let isIdea = tab == .idea
        VStack(spacing: 6) {
            Image(systemName: isIdea ? "lightbulb.fill" : "checkmark.circle.fill")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(palette.tagColor)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: palette.rowCornerRadius)
                        .fill(palette.rowBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: palette.rowCornerRadius)
                        .stroke(palette.rowBorder, lineWidth: 1)
                )
            Text(verbatim: isIdea ? "还没有灵感" : "暂时没有待办")
                .font(.system(size: 12.5, weight: .bold, design: palette.fontDesign))
                .foregroundStyle(palette.panelForeground)
            Text(verbatim: isIdea ? "还没有灵感，点上方麦克风记录" : "暂时没有待办，点上方麦克风说一句")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.panelMuted)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 12)
    }
}

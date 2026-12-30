import Observation
import SwiftUI

@MainActor @Observable final class MinuteClock {
    private(set) var now: Date = .now

    func refresh(_ date: Date = .now) {
        now = date
    }
}

enum Ink {
    static let blue = Color(red: 0.18, green: 0.37, blue: 0.91)
    static let violet = Color(red: 0.53, green: 0.34, blue: 0.86)
    static let paper = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.055, green: 0.063, blue: 0.09, alpha: 1)
        : UIColor(red: 0.955, green: 0.965, blue: 0.985, alpha: 1) })
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
}

extension View {
    func surface(_ padding: CGFloat = 16) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
    }
    func circleTool() -> some View {
        self.font(.system(size: 18, weight: .medium)).foregroundStyle(.primary)
            .frame(width: 44, height: 44).background(Ink.card, in: Circle())
    }
}

/// Scalable artwork clipped to the countdown, independent of device coordinates.
struct BlueHour: View, Equatable {
    var late = false
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let a = late ? Color(red: 0.55, green: 0.15, blue: 0.29) : Color(red: 0.085, green: 0.19, blue: 0.52)
            let b = late ? Color(red: 0.98, green: 0.52, blue: 0.35) : Color(red: 0.41, green: 0.62, blue: 1)
            let bottom = CGPoint(x: w, y: h * 0.86)
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [a,b]), startPoint: .zero, endPoint: bottom))
            let sun = CGPoint(x: w * 0.85, y: h * 0.38)
            let radius = min(w * 0.083, h * 0.18)
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(Gradient(colors: [.white.opacity(0.40),.clear]), center: sun, startRadius: radius * 0.8, endRadius: radius * 2.45))
            ctx.fill(Path(ellipseIn: CGRect(x: sun.x-radius, y: sun.y-radius, width: radius*2, height: radius*2)), with: .color(Color(red: 1, green: 0.936, blue: 0.797)))
            for i in 0..<27 {
                let x = CGFloat((i*79+13)%113) / 113, y = CGFloat((i*31+15)%53) / 91
                let r: CGFloat = i % 5 == 0 ? 2.5 : 1.4
                ctx.fill(Path(ellipseIn: CGRect(x: x*w, y: h*y, width: r, height: r)), with: .color(.white.opacity(0.7)))
            }
            for i in 0...3 {
                var hill = Path(); hill.move(to: CGPoint(x: 0,y: h))
                let step = CGFloat(i) * 0.116
                for j in 0...100 {
                    let x = CGFloat(j)/100
                    let y = 0.81 + step - 0.34*x + sin(9*x + CGFloat(i)*2) * 0.055 + cos(19*x + CGFloat(i)) * 0.02
                    hill.addLine(to: CGPoint(x: w*x,y: h*y))
                }
                hill.addLine(to: CGPoint(x:w, y:h)); hill.closeSubpath()
                ctx.fill(hill, with: .color(i == 0 ? .white.opacity(0.25) : a.opacity(0.27 + CGFloat(i)*0.14)))
            }
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [a.opacity(0.95),a.opacity(0.73),.clear]), startPoint: .zero, endPoint: CGPoint(x:w*0.84,y:0)))
        }.accessibilityHidden(true)
    }
}

private struct HeroBackdrop: View, Equatable {
    let late: Bool
    let dim: Bool

    var body: some View {
        BlueHour(late: late)
            .overlay(.black.opacity(dim ? 0.32 : 0))
    }
}

private struct CountdownSchedule: TimelineSchedule {
    let deadline: Date
    let timed: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> Entries {
        Entries(current: startDate, deadline: deadline, timed: timed, lowFrequency: mode == .lowFrequency)
    }

    struct Entries: Sequence, IteratorProtocol {
        var current: Date
        let deadline: Date
        let timed: Bool
        let lowFrequency: Bool

        mutating func next() -> Date? {
            let date = current
            let delta = deadline.timeIntervalSince(date)
            let step: TimeInterval
            if lowFrequency {
                step = 60
            } else if timed && delta > 0 && delta < 86400 {
                step = delta < 1 ? Swift.max(0.05, delta + 0.01) : 1
            } else if timed && delta >= 86400 {
                let toDay = delta - 86400
                step = toDay < 60 ? Swift.max(1, toDay + 0.05) : 60
            } else if !timed && delta > 0 && delta < 60 {
                step = Swift.max(1, delta + 0.05)
            } else {
                step = 60
            }
            current = date.addingTimeInterval(step)
            return date
        }
    }
}

struct Hero: View {
    let record: Record?
    var inDetail = false
    @Environment(\.dynamicTypeSize) var typeSize

    var body: some View {
        if let record, let due = record.due {
            let deadline = Deadline.at(due, timed: record.hasTime)
            TimelineView(CountdownSchedule(deadline: deadline, timed: record.hasTime)) { time in
                let late = deadline <= time.date
                card(late: late) {
                    Label(late ? "已过截止时间" : (inDetail ? "距截止还有" : "最近截止"), systemImage: "hourglass").font(.subheadline.bold())
                    Text(Deadline.remaining(due, timed: record.hasTime, now: time.date))
                        .font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    Text(record.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(Deadline.label(due, timed: record.hasTime)).font(.subheadline).foregroundStyle(.white.opacity(0.9))
                }
            }
        } else {
            card(late: false) {
                Label("念时", systemImage: "sparkles").font(.subheadline.weight(.medium))
                Text("此刻，想到什么？").font(.title2.bold())
                Text("说一句话，记下待办或灵感。").font(.subheadline)
            }
        }
    }

    private func card<Content: View>(late: Bool, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, typeSize.isAccessibilitySize ? 0 : 44).padding(21)
            .foregroundStyle(.white)
            .background { HeroBackdrop(late: late, dim: typeSize.isAccessibilitySize).equatable() }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

struct RecordRow: View {
    enum Batch { case selectable(Bool), unavailable }

    let item: Record
    var active: Bool = false
    var batch: Batch? = nil
    var now: Date? = nil
    let select: () -> Void
    @EnvironmentObject var store: Notebook
    var body: some View {
        if let batch {
            switch batch {
            case .selectable(let picked):
                Button(action: select) {
                    HStack(alignment: .top, spacing: 0) {
                        badge(picked ? "checkmark.circle.fill" : "circle", color: picked ? Ink.blue : .secondary)
                            .accessibilityHidden(true)
                        titleBlock
                    }.contentShape(Rectangle())
                }.accessibilityIdentifier("batchIdeaRow").accessibilityAddTraits(picked ? .isSelected : [])
                    .modifier(RowSurface(active: picked))
            case .unavailable:
                HStack(alignment: .top, spacing: 0) {
                    badge("checklist", color: .secondary).accessibilityHidden(true)
                    titleBlock
                }.modifier(RowSurface(active: false))
                    .accessibilityElement(children: .combine).accessibilityHint("仅可批量选择灵感")
                    .accessibilityIdentifier("batchExcludedRow")
            }
        } else {
            normalRow.contextMenu {
                Button(item.pinned ? "取消置顶" : "置顶", systemImage: "pin") { item.pinned.toggle(); store.persist() }
                RecordActions(item: item, close: {})
                Button("移到回收站", systemImage: "trash", role: .destructive) { store.trash(item) }
            }.swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) { store.trash(item) } label: {
                    Label("移到回收站", systemImage: "trash")
                }.accessibilityIdentifier("swipeTrash")
                if !item.isDone {
                    Button { store.postpone(item, days: 1) } label: {
                        Label("延期一天", systemImage: "clock.arrow.circlepath")
                    }.tint(Ink.blue).accessibilityIdentifier("swipePostpone")
                }
            }
        }
    }
    private var normalRow: some View {
        HStack(alignment: .top, spacing: 0) {
            Button {
                store.toggle(item)
            } label: {
                badge(item.isDone ? "checkmark.circle.fill" : (item.kind == .idea ? "lightbulb.circle" : "circle"),
                      color: item.isDone ? .green : (item.kind == .idea ? Ink.violet : .secondary))
            }.accessibilityLabel(item.isDone ? "恢复：\(item.title)" : "完成：\(item.title)")
                .accessibilityIdentifier(item.isDone ? "undoDone" : "finishRow")
                .sensoryFeedback(.success, trigger: item.isDone) { _, value in value }
            Button(action: select) { titleBlock }.accessibilityIdentifier("openRow")
        }.modifier(RowSurface(active: active))
    }
    private func badge(_ icon: String, color: Color) -> some View {
        Image(systemName: icon).font(.system(size: 24)).foregroundStyle(color).frame(width: 44, height: 44)
    }
    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if item.favorite { Image(systemName: "star.fill").font(.caption).foregroundStyle(.orange) }
                if item.priority != 0 { Image(systemName: item.priority == 2 ? "exclamationmark.2" : "exclamationmark").font(.caption.bold()).foregroundStyle(.red) }
                if item.pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.orange) }
                Text(item.title).strikethrough(item.isDone).font(.body.weight(.medium))
                    .foregroundStyle(item.isDone ? .secondary : .primary).fixedSize(horizontal: false, vertical: true)
            }
            if item.kind == .idea && !item.note.isEmpty {
                Text(item.note).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let due = item.due {
                DueCaption(due: due, hasTime: item.hasTime, isDone: item.isDone, hasCalendar: item.calendarID != nil, now: now)
            }
            if !item.tags.isEmpty || !item.subtasks.isEmpty {
                Text(([item.subtasks.isEmpty ? "" : "☑ \(item.checked.count)/\(item.subtasks.count)"] + item.tags.map { "#" + $0 }).filter { !$0.isEmpty }.joined(separator: "  "))
                    .font(.caption).foregroundStyle(item.kind == .idea ? Ink.violet : Color.secondary)
            }
            if item.syncError != nil { Label("日历待处理", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
        }.padding(.vertical, 10).padding(.trailing, 10).padding(.leading, 3)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
    }
    private struct DueCaption: View {
        let due: Date
        let hasTime: Bool
        let isDone: Bool
        let hasCalendar: Bool
        let now: Date?
        @Environment(MinuteClock.self) private var clock: MinuteClock?

        var body: some View {
            let reference = now ?? clock?.now ?? .now
            let late = !isDone && Deadline.at(due, timed: hasTime) <= reference
            let caption = (late ? "已逾期 · " : "") + Deadline.label(due, timed: hasTime)
            Label(caption, systemImage: hasCalendar ? "calendar.badge.checkmark" : "clock")
                .font(.subheadline).foregroundStyle(late ? Color.red : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    private struct RowSurface: ViewModifier {
        let active: Bool
        func body(content: Content) -> some View {
            content.padding(.vertical, 5).padding(.horizontal, 6).buttonStyle(.plain)
                .background(active ? Color.accentColor.opacity(0.12) : Ink.card, in: RoundedRectangle(cornerRadius: 18))
        }
    }
}

import SwiftUI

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
struct BlueHour: View {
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

struct Hero: View {
    let record: Record?
    var inDetail = false
    @Environment(\.dynamicTypeSize) var typeSize
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { time in
            let late = (record?.deadline ?? .distantFuture) <= time.date
            VStack(alignment: .leading, spacing: 10) {
                if let record, let due = record.due {
                    Label(late ? "已过截止时间" : (inDetail ? "距截止还有" : "最近截止"), systemImage: "hourglass").font(.subheadline.bold())
                    Text(Deadline.remaining(due, timed: record.hasTime, now: time.date))
                        .font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    Text(record.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(Deadline.label(due, timed: record.hasTime)).font(.subheadline).foregroundStyle(.white.opacity(0.9))
                } else {
                    Label("念时", systemImage: "sparkles").font(.subheadline.weight(.medium))
                    Text("此刻，想到什么？").font(.title2.bold())
                    Text("说一句话，记下待办或灵感。") .font(.subheadline)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, typeSize.isAccessibilitySize ? 0 : 44).padding(21)
                .foregroundStyle(.white).background {
                    BlueHour(late: late).overlay(.black.opacity(typeSize.isAccessibilitySize ? 0.32 : 0))
                }
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
    }
}

struct RecordRow: View {
    let item: Record
    var active: Bool = false
    let select: () -> Void
    @EnvironmentObject var store: Notebook
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false
    var body: some View {
        rowContent
            .offset(x: revealed ? -144 : 0)
            .overlay(alignment: .trailing) {
                if revealed {
                    HStack(spacing: 2) {
                        if !item.isDone {
                            Button { revealed = false; store.postpone(item, days: 1) } label: {
                                Label("延期一天", systemImage: "clock.arrow.circlepath").frame(width: 68, height: 54).background(Ink.blue)
                            }.accessibilityIdentifier("swipePostpone")
                        }
                        Button { revealed = false; store.trash(item) } label: {
                            Label("移到回收站", systemImage: "trash").frame(width: 68, height: 54).background(.red)
                        }.accessibilityIdentifier("swipeTrash")
                    }.buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16)).transition(.move(edge: .trailing))
                }
            }.clipped().contentShape(Rectangle())
            .gesture(RowPan { left in
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { revealed = left }
            })
    }
    private var rowContent: some View {
        HStack(alignment: .top, spacing: 0) {
            Button {
                store.toggle(item)
            } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : (item.kind == .idea ? "lightbulb.circle" : "circle"))
                    .font(.system(size: 24)).foregroundStyle(item.isDone ? .green : (item.kind == .idea ? Ink.violet : .secondary))
                    .frame(width: 44, height: 44)
            }.accessibilityLabel(item.isDone ? "恢复：\(item.title)" : "完成：\(item.title)")
                .accessibilityIdentifier(item.isDone ? "undoDone" : "finishRow")
                .sensoryFeedback(.success, trigger: item.isDone) { _, value in value }
            Button { if revealed { revealed = false } else { select() } } label: {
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
                        TimelineView(.periodic(from: .now, by: 60)) { tick in
                            let late = !item.isDone && (item.deadline ?? .distantFuture) <= tick.date
                            let caption = (late ? "已逾期 · " : "") + Deadline.label(due, timed: item.hasTime)
                            Label(caption, systemImage: item.calendarID != nil ? "calendar.badge.checkmark" : "clock")
                                .font(.subheadline).foregroundStyle(late ? Color.red : Color.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !item.tags.isEmpty || !item.subtasks.isEmpty {
                        Text(([item.subtasks.isEmpty ? "" : "☑ \(item.checked.count)/\(item.subtasks.count)"] + item.tags.map { "#" + $0 }).filter { !$0.isEmpty }.joined(separator: "  "))
                            .font(.caption).foregroundStyle(item.kind == .idea ? Ink.violet : Color.secondary)
                    }
                    if item.syncError != nil { Label("日历待处理", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                }.padding(.vertical, 10).padding(.trailing, 10).padding(.leading, 3)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.accessibilityIdentifier("openRow")
        }.padding(.vertical, 5).padding(.horizontal, 6).buttonStyle(.plain)
            .background(active ? Color.accentColor.opacity(0.12) : Ink.card, in: RoundedRectangle(cornerRadius: 18))
            .contextMenu {
                Button(item.pinned ? "取消置顶" : "置顶", systemImage: "pin") { item.pinned.toggle(); store.persist() }
                RecordActions(item: item, close: {})
                Button("移到回收站", systemImage: "trash", role: .destructive) { store.trash(item) }
            }
    }
}

// Let vertical drags stay with ScrollView. A recognized horizontal pan only
// reveals actions; even a full swipe cannot delete without a separate tap.
private struct RowPan: UIGestureRecognizerRepresentable {
    let finish: (Bool) -> Void
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }
    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        guard pan.state == .ended else { return }
        let dx = pan.translation(in: nil).x
        if abs(dx) >= 30 { finish(dx < 0) }
    }
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: nil)
            return abs(v.x) > 1.5 * abs(v.y)
        }
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

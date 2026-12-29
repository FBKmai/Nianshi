import SwiftUI
import WidgetKit

/// Static character art stays out of the status transitions. All dimensions are
/// relative to the widget, not a particular device's Home Screen grid.
struct CapturePoster: View {
    let assistant: CaptureAssistant
    let style: CaptureStyle
    let medium: Bool
    let fullColor: Bool
    let artWidth: CGFloat

    static let ink = Color(red: 0.065, green: 0.067, blue: 0.09)
    static let lime = Color(red: 0.81, green: 1, blue: 0.18)
    static let red = Color(red: 0.93, green: 0.075, blue: 0.18)

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if fullColor {
                backdrop
            } else {
                // Tinted and clear Home Screens remove background colors. Keep
                // the silhouettes of the stripes / cut paper behind the portrait.
                backdrop.opacity(0.20).widgetAccentable()
            }
            Image(assistant.rawValue)
                .resizable()
                .widgetAccentedRenderingMode(fullColor ? .fullColor : .accentedDesaturated)
                .scaledToFit()
                .frame(width: artWidth)
                .shadow(color: fullColor ? .white : .clear, radius: 0, x: -2, y: 1)
                .shadow(color: fullColor ? .white : .clear, radius: 0, x: 2, y: 0)
                .offset(x: medium ? 0 : 3, y: medium ? 2 : 1)
                .mask {
                    if medium || fullColor { Rectangle() }
                    else { LinearGradient(stops: [.init(color: .black, location: 0.68), .init(color: .clear, location: 0.84)],
                                          startPoint: .top, endPoint: .bottom) }
                }
                .allowsHitTesting(false)
            if !medium && fullColor {
                // An angled opaque text bed keeps the title clear of the cropped shoulders.
                Canvas { context, size in
                    let w = size.width, h = size.height
                    let edge = Path { path in
                        path.move(to: CGPoint(x: 0, y: h * 0.53))
                        if style == .paper {
                            path.addLine(to: CGPoint(x: w * 0.40, y: h * 0.60))
                            path.addLine(to: CGPoint(x: w * 0.58, y: h * 0.49))
                            path.addLine(to: CGPoint(x: w, y: h * 0.55))
                        } else {
                            path.addLine(to: CGPoint(x: w, y: h * 0.60))
                        }
                        path.addLine(to: CGPoint(x: w, y: h))
                        path.addLine(to: CGPoint(x: 0, y: h))
                        path.closeSubpath()
                    }
                    context.stroke(edge, with: .color(style == .street ? Self.lime : .white), lineWidth: 4)
                    context.fill(edge, with: .color(Self.ink))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var backdrop: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let accent = style == .street ? Self.lime : Self.red
            // Coordinates relative to the right-hand artwork column.
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: w + (x - 1) * artWidth, y: y * h)
            }
            func polygon(_ points: [CGPoint], _ color: Color) {
                var path = Path()
                path.addLines(points)
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }
            if style == .street {
                polygon([point(0.48, 0), point(1, 0), point(1, 1), point(-0.10, 1)], accent)
                for offset: CGFloat in [0.31, 0.38] {
                    polygon([point(offset, 0), point(offset + 0.036, 0),
                             point(offset - 0.126, 0.28), point(offset - 0.162, 0.28)], accent)
                }
            } else {
                polygon([point(0.32, 0), point(1, 0), point(1, 1), point(0.07, 1),
                         point(0.16, 0.76), point(-0.2, 0.63), point(0.06, 0.51), point(-0.14, 0.27), point(0.38, 0.34)], accent)
                polygon([point(-0.14, 0.27), point(0.17, 0.44), point(0.09, 0.52)], .white)
                polygon([point(0.18, 0), point(0.25, 0), point(0.30, 0.21)], .white)
                polygon([point(1, 0.1), point(1, 0.3), point(0.66, 0.43)], .white)
            }
            var dots = Path()
            for row in 0..<12 {
                for col in 0..<16 {
                    let radius = CGFloat(col + 2) * 0.095
                    let x = w - CGFloat(16 - col) * 6 + CGFloat(row % 2) * 3
                    dots.addEllipse(in: CGRect(x: x, y: CGFloat(row * 6), width: radius * 2, height: radius * 2))
                }
            }
            context.fill(dots, with: .color(Self.ink.opacity(0.35)))
        }
    }
}

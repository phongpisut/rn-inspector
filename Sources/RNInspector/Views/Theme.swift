import AppKit
import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

enum Theme {
    static let bg = Color(hex: 0x0C0C10)
    static let panel = Color.white.opacity(0.035)
    static let panelHi = Color.white.opacity(0.06)
    static let stroke = Color.white.opacity(0.08)
    static let text1 = Color.white.opacity(0.92)
    static let text2 = Color.white.opacity(0.62)
    static let text3 = Color.white.opacity(0.38)

    static let red = Color(hex: 0xFF4D5E)
    static let orange = Color(hex: 0xFF8A3D)
    static let yellow = Color(hex: 0xFBC531)
    static let green = Color(hex: 0x2EE6A6)
    static let teal = Color(hex: 0x2DD4BF)
    static let blue = Color(hex: 0x5B8CFF)
    static let purple = Color(hex: 0xA78BFA)
    static let pink = Color(hex: 0xF472B6)
    static let claude = Color(hex: 0xD97757)

    static let accent = LinearGradient(colors: [red, orange], startPoint: .leading, endPoint: .trailing)

    static func method(_ m: String) -> Color {
        switch m.uppercased() {
        case "GET": blue
        case "POST": green
        case "PUT": orange
        case "PATCH": yellow
        case "DELETE": red
        default: purple
        }
    }

    static func status(_ r: NetworkRequest) -> Color {
        if r.phase == .failed { return red }
        guard let s = r.status else { return text3 }
        switch s {
        case ..<300: return green
        case ..<400: return teal
        case ..<500: return orange
        default: return red
        }
    }

    static func duration(_ ms: Double?) -> Color {
        guard let ms else { return text3 }
        switch ms {
        case ..<250: return green
        case ..<800: return yellow
        case ..<2000: return orange
        default: return red
        }
    }

    static let mono = Font.system(size: 12, design: .monospaced)
}

// MARK: - Background

struct AnimatedBackground: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let cx = Float(0.5 + 0.14 * cos(t * 0.21)), cy = Float(0.5 + 0.12 * sin(t * 0.27))
            let ly = Float(0.5 + 0.10 * sin(t * 0.33)), ry = Float(0.5 + 0.10 * cos(t * 0.29))
            MeshGradient(
                width: 3, height: 3,
                points: [
                    SIMD2(0, 0), SIMD2(0.5, 0), SIMD2(1, 0),
                    SIMD2(0, ly), SIMD2(cx, cy), SIMD2(1, ry),
                    SIMD2(0, 1), SIMD2(0.5, 1), SIMD2(1, 1),
                ],
                colors: [
                    Color(hex: 0x0B0B10), Color(hex: 0x15101A), Color(hex: 0x0B0B10),
                    Color(hex: 0x1B0E13), Color(hex: 0x0E1020), Color(hex: 0x0B1618),
                    Color(hex: 0x0B0B10), Color(hex: 0x16100C), Color(hex: 0x0B0B10),
                ]
            )
        }
        .background(Theme.bg)
    }
}

/// Field of dots with a gentle idle wave; every network request launches a ripple across it
/// (inspired by anime.js' staggered grid demos).
struct DotGridField: View {
    var trigger: Int
    @State private var ripples: [(start: Date, x: CGFloat)] = []

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            Canvas { g, size in
                let now = ctx.date
                let t = now.timeIntervalSinceReferenceDate
                let spacing: CGFloat = 13
                let cols = Int(size.width / spacing) + 1
                let rows = Int(size.height / spacing) + 1
                for r in 0..<rows {
                    for c in 0..<cols {
                        let x = CGFloat(c) * spacing + 6, y = CGFloat(r) * spacing + 6
                        var alpha = 0.07 + 0.05 * sin(t * 1.3 + Double(c) * 0.32 + Double(r) * 0.7)
                        var radius: CGFloat = 1.3
                        for rp in ripples {
                            let age = now.timeIntervalSince(rp.start)
                            guard age < 1.6 else { continue }
                            let d = hypot(x - rp.x * size.width, y - size.height / 2)
                            let diff = abs(d - CGFloat(age) * 460)
                            if diff < 46 {
                                let k = Double(1 - diff / 46) * (1 - age / 1.6)
                                alpha += 0.7 * k
                                radius += 1.8 * CGFloat(k)
                            }
                        }
                        let mix = Double(c) / Double(max(cols, 1))
                        let color = mix < 0.5 ? Theme.red : Theme.orange
                        g.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                               with: .color(color.opacity(min(alpha, 1))))
                    }
                }
            }
        }
        .onChange(of: trigger) {
            let now = Date()
            ripples.removeAll { now.timeIntervalSince($0.start) > 1.6 }
            if let last = ripples.last, now.timeIntervalSince(last.start) < 0.12 { return }
            ripples.append((now, .random(in: 0.08...0.92)))
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Small animated pieces

struct PulseOrb: View {
    let color: Color
    var active = true
    var size: CGFloat = 10

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let p = (t / 2.2 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .stroke(color.opacity(active ? (1 - p) * 0.7 : 0), lineWidth: 1.3)
                        .frame(width: size, height: size)
                        .scaleEffect(1 + p * 1.9)
                }
                Circle().fill(color).frame(width: size, height: size).shadow(color: color.opacity(0.9), radius: 6)
            }
            .frame(width: size * 3, height: size * 3)
        }
    }
}

struct TypingDots: View {
    var color: Color = Theme.claude

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { i in
                    let k = max(0, sin(t * 6.5 - Double(i) * 0.8))
                    Circle().fill(color).frame(width: 6, height: 6).offset(y: -5 * k).opacity(0.45 + 0.55 * k)
                }
            }
            .frame(height: 16)
        }
    }
}

/// Staggered spring entrance (anime.js `stagger()` + spring easing).
struct StaggerIn: ViewModifier {
    var index: Int = 0
    var enabled = true
    var step = 0.035
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown || !enabled ? 1 : 0)
            .offset(y: shown || !enabled ? 0 : 14)
            .scaleEffect(shown || !enabled ? 1 : 0.97, anchor: .top)
            .onAppear {
                guard enabled else { return }
                withAnimation(.spring(response: 0.5, dampingFraction: 0.7).delay(Double(min(index, 16)) * step)) { shown = true }
            }
    }
}

extension View {
    func staggerIn(_ index: Int = 0, enabled: Bool = true, step: Double = 0.035) -> some View {
        modifier(StaggerIn(index: index, enabled: enabled, step: step))
    }

    func glassCard(cornerRadius: CGFloat = 12, highlighted: Bool = false) -> some View {
        background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(highlighted ? Theme.panelHi : Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).stroke(Theme.stroke))
    }
}

struct CopyButton: View {
    let title: String
    var icon = "doc.on.doc"
    let value: () -> String
    @State private var copied = false

    var body: some View {
        Button {
            copyToPasteboard(value())
            withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { copied = false }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: copied ? "checkmark" : icon)
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(copied ? Theme.green : Theme.text2)
                Text(copied ? "Copied" : title)
                    .foregroundStyle(copied ? Theme.green : Theme.text1)
            }
            .lineLimit(1)
            .fixedSize()
            .font(.system(size: 11.5, weight: .medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(copied ? Theme.green.opacity(0.14) : Color.white.opacity(0.06)))
            .overlay(Capsule().stroke(copied ? Theme.green.opacity(0.5) : Theme.stroke))
            .scaleEffect(copied ? 1.06 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Copy \(title)")
    }
}

struct PillButton: View {
    let title: String
    let icon: String
    var prominent = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
            }
            .lineLimit(1)
            .fixedSize()
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(prominent ? .white : Theme.text1)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background {
                if prominent {
                    Capsule().fill(Theme.accent).shadow(color: Theme.red.opacity(hover ? 0.6 : 0.3), radius: hover ? 10 : 5)
                } else {
                    Capsule().fill(Color.white.opacity(hover ? 0.1 : 0.06))
                }
            }
            .overlay(Capsule().stroke(prominent ? Color.clear : Theme.stroke))
            .scaleEffect(hover ? 1.04 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { hover = h } }
    }
}

struct IconButton: View {
    let icon: String
    var help: String = ""
    var active = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? Theme.orange : (hover ? Theme.text1 : Theme.text2))
                .frame(width: 30, height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(hover || active ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
}

struct MethodBadge: View {
    let method: String

    var body: some View {
        Text(method.uppercased())
            .font(.system(size: 9.5, weight: .heavy, design: .rounded))
            .foregroundStyle(Theme.method(method))
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .lineLimit(1)
            .fixedSize()
            .frame(minWidth: 46)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.method(method).opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.method(method).opacity(0.3)))
    }
}

struct Chip: View {
    let icon: String
    let text: String
    var color: Color = Theme.text2

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 9, weight: .bold))
            Text(text).font(.system(size: 10.5, weight: .medium)).monospacedDigit()
        }
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.1)))
    }
}

struct ScreenTag: View {
    let name: String
    var estimated = false

    var body: some View {
        Text(estimated ? "≈ \(name)" : name)
            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.orange.opacity(0.9))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Theme.orange.opacity(0.1)))
            .opacity(estimated ? 0.6 : 1)
            .lineLimit(1)
            .fixedSize()
            .help(estimated ? "Screen estimated from timing (request not made through JS fetch/XHR)" : "Screen tagged when the request was sent")
    }
}

struct SearchField: View {
    @Binding var text: String
    var prompt: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text3)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 12))
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.text3) }
                    .buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: 280)
        .background(Capsule().fill(Color.white.opacity(0.05)))
        .overlay(Capsule().stroke(Theme.stroke))
        .animation(.spring(response: 0.3), value: text.isEmpty)
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    let subtitle: String
    @State private var float = false

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.orange.opacity(0.08)).frame(width: 96, height: 96).scaleEffect(float ? 1.08 : 0.94)
                Circle().stroke(Theme.orange.opacity(0.2), lineWidth: 1).frame(width: 124, height: 124).scaleEffect(float ? 0.96 : 1.06)
                Image(systemName: icon).font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .offset(y: float ? -4 : 4)
            }
            Text(title).font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(Theme.text1)
            Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.text3).multilineTextAlignment(.center).frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) { float = true } }
    }
}

struct SectionHeader<Trailing: View>: View {
    let title: String
    var count: Int?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10.5, weight: .bold)).tracking(1.1).foregroundStyle(Theme.text3)
            if let count { Text("\(count)").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(Theme.text3) }
            Spacer()
            trailing()
        }
    }
}

// MARK: - Code view (NSTextView: fast, selectable, ⌘F find)

struct CodeTextView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        let tv = scroll.documentView as! NSTextView
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.textContainerInset = NSSize(width: 8, height: 10)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard context.coordinator.last != text, let tv = scroll.documentView as? NSTextView else { return }
        context.coordinator.last = text
        tv.textStorage?.setAttributedString(Highlighter.attributed(text))
        tv.scroll(.zero)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var last: String? }
}

enum Highlighter {
    private static let string = try! NSRegularExpression(pattern: #""(?:[^"\\]|\\.)*""#)
    private static let key = try! NSRegularExpression(pattern: #"("(?:[^"\\]|\\.)*")\s*:"#)
    private static let number = try! NSRegularExpression(pattern: #"(?<![\w"])-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b"#)
    private static let literal = try! NSRegularExpression(pattern: #"\b(?:true|false|null)\b"#)

    static func attributed(_ text: String) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 2
        let out = NSMutableAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: NSColor(white: 0.88, alpha: 1), .paragraphStyle: para,
        ])
        let ns = text as NSString
        guard ns.length < 1_500_000, text.first(where: { !$0.isWhitespace }).map({ $0 == "{" || $0 == "[" }) == true else { return out }
        let range = NSRange(location: 0, length: ns.length)
        func paint(_ re: NSRegularExpression, _ color: NSColor, group: Int = 0) {
            re.enumerateMatches(in: text, range: range) { m, _, _ in
                if let r = m?.range(at: group), r.location != NSNotFound { out.addAttribute(.foregroundColor, value: color, range: r) }
            }
        }
        paint(number, NSColor(Theme.orange))
        paint(literal, NSColor(Theme.purple))
        paint(string, NSColor(Theme.green))
        paint(key, NSColor(Theme.blue), group: 1)
        return out
    }
}

/// Wrapping row layout: lays children left-to-right and starts a new line when space runs out.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(i)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

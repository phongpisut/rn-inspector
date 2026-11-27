import SwiftUI

struct JourneyView: View {
    @Environment(InspectorStore.self) private var store

    var body: some View {
        HSplitView {
            VisitTimeline()
                .frame(minWidth: 290, idealWidth: 360, maxWidth: 480)
            Group {
                if let v = store.visit(store.selectedVisitID) ?? store.currentVisit {
                    VisitDetail(visit: v).id(v.id)
                } else {
                    EmptyState(icon: "map", title: "No screens yet",
                               subtitle: "As you navigate the app, each screen appears here with the APIs it called and how long each took.")
                }
            }
            .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Timeline

struct VisitTimeline: View {
    @Environment(InspectorStore.self) private var store

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            HStack {
                Text("JOURNEY").font(.system(size: 10.5, weight: .bold)).tracking(1.3).foregroundStyle(Theme.text3)
                Spacer()
                Toggle("Follow live", isOn: $store.followLiveScreen)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 11))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(store.visits.enumerated()), id: \.element.id) { index, v in
                            VisitNode(visit: v, index: index,
                                      isFirst: index == 0, isLast: index == store.visits.count - 1,
                                      selected: (store.selectedVisitID ?? store.currentVisit?.id) == v.id)
                                .id(v.id)
                                .onTapGesture {
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                        store.selectedVisitID = v.id
                                        store.followLiveScreen = v.isLive
                                    }
                                }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 20)
                }
                .onChange(of: store.visits.count) {
                    guard store.followLiveScreen, let last = store.visits.last else { return }
                    withAnimation(.spring(response: 0.5)) { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
        .background(Color.black.opacity(0.12))
    }
}

struct VisitNode: View {
    @Environment(InspectorStore.self) private var store
    let visit: ScreenVisit
    let index: Int
    let isFirst: Bool
    let isLast: Bool
    let selected: Bool
    @State private var drawn = false
    @State private var popped = false

    var body: some View {
        let reqs = store.requests(in: visit)
        let errors = reqs.filter(\.isError).count
        let totalMs = reqs.compactMap(\.durationMs).reduce(0, +)
        HStack(alignment: .top, spacing: 12) {
            rail
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(visit.name)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.text1)
                        .lineLimit(1)
                    if visit.isLive { LiveBadge() }
                    Spacer(minLength: 4)
                    Text(Fmt.shortTime.string(from: visit.start))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.text3)
                }
                if visit.path.count > 1 {
                    Text(visit.path.dropLast().joined(separator: " › "))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                HStack(spacing: 5) {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Chip(icon: "clock", text: Fmt.seconds(visit.dwell))
                    }
                    Chip(icon: "arrow.up.arrow.down", text: "\(reqs.count) API", color: Theme.blue)
                    if totalMs > 0 { Chip(icon: "timer", text: Fmt.ms(totalMs), color: Theme.duration(totalMs / Double(max(reqs.count, 1)))) }
                    if errors > 0 { Chip(icon: "exclamationmark.triangle.fill", text: "\(errors)", color: Theme.red) }
                    if let n = visit.paramCount { Chip(icon: "curlybraces", text: "\(n) param\(n == 1 ? "" : "s")", color: Theme.purple) }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? Theme.orange.opacity(0.09) : Theme.panel))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.stroke), lineWidth: selected ? 1.2 : 1)
            )
            .shadow(color: selected ? Theme.red.opacity(0.18) : .clear, radius: 12, y: 4)
            .scaleEffect(selected ? 1.0 : 0.985, anchor: .leading)
            .padding(.bottom, 10)
            .contentShape(Rectangle())
        }
        .staggerIn(index % 14, step: 0.045)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.7).delay(Double(index % 14) * 0.045)) { drawn = true }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.45).delay(0.15 + Double(index % 14) * 0.045)) { popped = true }
        }
    }

    /// Path drawing on the rail (anime.js `createDrawable` / line drawing).
    private var rail: some View {
        ZStack(alignment: .top) {
            if !isLast {
                RailLine()
                    .trim(from: 0, to: drawn ? 1 : 0)
                    .stroke(LinearGradient(colors: [Theme.orange.opacity(0.7), Theme.red.opacity(0.25)], startPoint: .top, endPoint: .bottom),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .padding(.top, 24)
            }
            if visit.isLive {
                PulseOrb(color: Theme.orange, size: 10).offset(y: 3)
            } else {
                Circle()
                    .fill(selected ? Theme.orange : Theme.bg)
                    .overlay(Circle().stroke(Theme.orange.opacity(selected ? 1 : 0.6), lineWidth: 2))
                    .frame(width: 12, height: 12)
                    .scaleEffect(popped ? 1 : 0.1)
                    .padding(.top, 12)
            }
        }
        .frame(width: 30)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

struct RailLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return p
    }
}

struct LiveBadge: View {
    @State private var on = false

    var body: some View {
        Text("LIVE")
            .font(.system(size: 8.5, weight: .heavy))
            .tracking(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(Theme.accent))
            .opacity(on ? 1 : 0.55)
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { on = true } }
    }
}

// MARK: - Detail

struct VisitDetail: View {
    @Environment(InspectorStore.self) private var store
    @Environment(ClaudeAgent.self) private var agent
    @AppStorage("showClaude") private var showClaude = true
    let visit: ScreenVisit

    var body: some View {
        let reqs = store.requests(in: visit)
        let durations = reqs.compactMap(\.durationMs)
        let slowest = reqs.max { ($0.durationMs ?? 0) < ($1.durationMs ?? 0) }
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    if visit.path.count > 1 {
                        Text(visit.path.dropLast().joined(separator: " › "))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.text3)
                    }
                    HStack(spacing: 10) {
                        Text(visit.name)
                            .font(.system(size: 28, weight: .heavy, design: .rounded))
                            .foregroundStyle(LinearGradient(colors: [.white, Color(hex: 0xFFD1B8)], startPoint: .leading, endPoint: .trailing))
                        if visit.isLive { LiveBadge() }
                    }
                }
                Spacer()
                CopyButton(title: "Copy journey", icon: "list.bullet.rectangle") { store.context(for: visit) }
                PillButton(title: "Ask Claude about this screen", icon: "sparkles", prominent: true) {
                    agent.attach("Screen: \(visit.name)", icon: "map", content: store.context(for: visit))
                    withAnimation(.spring(response: 0.4)) { showClaude = true }
                }
            }
            .staggerIn(0)

            HStack(spacing: 10) {
                BigStat(label: "API calls", value: "\(reqs.count)", color: Theme.blue, icon: "arrow.up.arrow.down")
                BigStat(label: "Total API time", value: Fmt.ms(durations.reduce(0, +)), color: Theme.orange, icon: "sum")
                BigStat(label: "Average", value: Fmt.ms(durations.isEmpty ? nil : durations.reduce(0, +) / Double(durations.count)),
                        color: Theme.duration(durations.isEmpty ? nil : durations.reduce(0, +) / Double(durations.count)), icon: "gauge.with.dots.needle.50percent")
                BigStat(label: "Slowest", value: Fmt.ms(slowest?.durationMs), color: Theme.duration(slowest?.durationMs), icon: "tortoise.fill")
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    BigStat(label: "On screen", value: Fmt.seconds(visit.dwell), color: Theme.purple, icon: "clock.fill")
                }
            }
            .staggerIn(1)

            if let params = visit.params {
                ParamsCard(params: params, updates: visit.paramUpdates.count, name: visit.name)
                    .staggerIn(2)
            }

            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "API waterfall", count: reqs.count) {
                    let estimated = reqs.filter { $0.attribution == .estimated }.count
                    Text(estimated == 0 ? "All calls tagged at send time" : "≈ \(estimated) estimated from timing")
                        .font(.system(size: 10.5))
                        .foregroundStyle(estimated == 0 ? Theme.green.opacity(0.8) : Theme.text3)
                        .help("Tagged calls were attributed inside JS when sent. ≈ calls didn't go through JS fetch/XHR (or started before the inspector connected), so their screen is estimated from timestamps.")
                }
                if reqs.isEmpty {
                    Text("This screen hasn't made any API calls yet.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text3)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    Waterfall(start: visit.start, requests: reqs) { r in
                        withAnimation(.spring(response: 0.4)) {
                            store.selectedRequestID = r.id
                            store.selectedTab = .network
                        }
                    }
                }
            }
            .padding(14)
            .glassCard()
            .frame(maxHeight: .infinity, alignment: .top)
            .staggerIn(3)
        }
        .padding(20)
    }
}

extension ScreenVisit {
    /// Number of top-level params, or nil when the screen received none.
    var paramCount: Int? {
        guard let p = params, let d = p.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], !o.isEmpty else { return params == nil ? nil : 1 }
        return o.count
    }
}

struct ParamsCard: View {
    let params: String
    let updates: Int
    let name: String
    @State private var expanded = true

    private var pretty: String { Fmt.prettyJSON(params) ?? params }
    private var lines: Int { pretty.split(separator: "\n", omittingEmptySubsequences: false).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Route params") {
                if updates > 0 {
                    Text("updated \(updates)× via setParams")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.purple.opacity(0.85))
                        .help("The screen changed its params after it opened. This shows the latest values.")
                }
                CopyButton(title: "Copy", icon: "curlybraces") { pretty }
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { expanded.toggle() }
                } label: {
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                        .foregroundStyle(Theme.text3)
                }
                .buttonStyle(.plain)
            }
            if expanded {
                CodeTextView(text: pretty)
                    .frame(height: min(220, CGFloat(lines) * 16 + 14))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(14)
        .glassCard()
        .id(params) // replay the entrance when params change
    }
}

struct BigStat: View {
    let label: String
    let value: String
    let color: Color
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10, weight: .bold))
                Text(label.uppercased()).font(.system(size: 9, weight: .bold)).tracking(1)
            }
            .foregroundStyle(Theme.text3)
            Text(value)
                .font(.system(size: 20, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassCard()
    }
}

struct Waterfall: View {
    let start: Date
    let requests: [NetworkRequest]
    let onSelect: (NetworkRequest) -> Void

    private var span: Double {
        let ends = requests.map { r -> Double in
            let offset = max(0, r.startDate.timeIntervalSince(start) * 1000)
            return offset + (r.durationMs ?? Date().timeIntervalSince(r.received) * 1000)
        }
        return max(ends.max() ?? 1, 50) * 1.04
    }

    var body: some View {
        let span = span
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Color.clear.frame(width: 46 + 230 + 10)
                GeometryReader { g in
                    ForEach(0..<5, id: \.self) { i in
                        Text(Fmt.ms(span * Double(i) / 4))
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(Theme.text3)
                            .fixedSize()
                            .position(x: g.size.width * CGFloat(i) / 4, y: 6)
                    }
                }
                .frame(height: 14)
                Color.clear.frame(width: 64)
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 6)
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(Array(requests.enumerated()), id: \.element.id) { i, r in
                        WaterfallRow(req: r, index: i, start: start, span: span)
                            .onTapGesture { onSelect(r) }
                    }
                }
            }
        }
    }
}

struct WaterfallRow: View {
    let req: NetworkRequest
    let index: Int
    let start: Date
    let span: Double
    @State private var drawn = false
    @State private var hover = false

    // Split into small pieces so older Swift compilers (Xcode 16 on CI) can type-check it in time.
    private var offset: Double { max(0, req.startDate.timeIntervalSince(start) * 1000) }
    private var dur: Double { req.durationMs ?? Date().timeIntervalSince(req.received) * 1000 }
    private var ttfbFrac: Double { req.ttfbMs.map { min(1, $0 / max(dur, 0.001)) } ?? 1 }
    private var barColor: Color { Theme.duration(req.durationMs) }

    private var helpText: String {
        var t: String = "+\(Fmt.ms(offset)) · \(req.statusLabel) · TTFB \(Fmt.ms(req.ttfbMs))"
        if let f = req.appFrame { t += " · from \(f.short)" }
        if req.attribution == .estimated { t += " · screen estimated from timing" }
        return t + " · click to open in Network"
    }

    var body: some View {
        HStack(spacing: 10) {
            MethodBadge(method: req.method)
            label.frame(width: 230, alignment: .leading)
            GeometryReader { g in bar(width: g.size.width) }
                .frame(height: 20)
            durationLabel.frame(width: 64, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(hover ? 0.05 : 0)))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .help(helpText)
        .onAppear {
            let delay: Double = Double(min(index, 24)) * 0.045
            withAnimation(.spring(response: 0.7, dampingFraction: 0.72).delay(delay)) { drawn = true }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.75), value: req.durationMs)
    }

    private var label: some View {
        let estimated: Bool = req.attribution == .estimated
        return VStack(alignment: .leading, spacing: 1) {
            Text((estimated ? "≈ " : "") + req.path)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(req.isError ? Color(hex: 0xFFB4BC) : Theme.text1)
                .opacity(estimated ? 0.65 : 1)
                .lineLimit(1)
                .truncationMode(.middle)
            if let f = req.appFrame {
                Text("\(f.method) · \(f.fileName)")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(Theme.purple.opacity(0.8))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    private func bar(width total: CGFloat) -> some View {
        let x: CGFloat = total * CGFloat(offset / span)
        let w: CGFloat = max(4, total * CGFloat(dur / span))
        let ttfbW: CGFloat = w * CGFloat(ttfbFrac)
        return ZStack(alignment: .leading) {
            ForEach(1..<4, id: \.self) { i in
                Rectangle().fill(Color.white.opacity(0.04)).frame(width: 1)
                    .offset(x: total * CGFloat(i) / 4)
            }
            HStack(spacing: 0) {
                Rectangle().fill(barColor.opacity(0.45)).frame(width: ttfbW)
                Rectangle().fill(barColor)
            }
            .frame(width: drawn ? w : 0, height: 10)
            .clipShape(Capsule())
            .shadow(color: barColor.opacity(hover ? 0.7 : 0.3), radius: hover ? 8 : 4)
            .offset(x: x)
            .opacity(req.phase == .pending ? 0.5 : 1)
        }
        .frame(maxHeight: .infinity)
    }

    private var durationLabel: some View {
        HStack(spacing: 4) {
            if req.isError {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.red).font(.system(size: 9))
            }
            Text(req.phase == .pending ? "…" : Fmt.ms(req.durationMs))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(barColor)
        }
    }
}

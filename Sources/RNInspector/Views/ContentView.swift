import SwiftUI

struct ContentView: View {
    @Environment(InspectorStore.self) private var store
    @AppStorage("showClaude") private var showClaude = true

    var body: some View {
        ZStack {
            AnimatedBackground().ignoresSafeArea()
            VStack(spacing: 0) {
                HeaderBar(showClaude: $showClaude)
                ZStack {
                    switch store.selectedTab {
                    case .console: ConsoleView().transition(.tabSwap)
                    case .network: NetworkView().transition(.tabSwap)
                    case .journey: JourneyView().transition(.tabSwap)
                    case .layout: LayoutView().transition(.tabSwap)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .inspector(isPresented: $showClaude) {
            ClaudePanel()
                .inspectorColumnWidth(min: 340, ideal: 420, max: 680)
        }
    }
}

extension AnyTransition {
    static var tabSwap: AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .offset(y: 12)).combined(with: .scale(scale: 0.99)),
                    removal: .opacity)
    }
}

struct HeaderBar: View {
    @Environment(InspectorStore.self) private var store
    @Environment(\.openSettings) private var openSettings
    @Binding var showClaude: Bool

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                ConnectionBadge()
                Spacer(minLength: 12)
                StatsStrip()
                Divider().frame(height: 22).overlay(Theme.stroke)
                IconButton(icon: "trash", help: "Clear (⌘K)") { store.clear() }
                IconButton(icon: "square.and.arrow.up", help: "Export capture as JSONL (⇧⌘E)") { store.exportJSONL() }
                IconButton(icon: "sparkles", help: "Toggle Claude panel", active: showClaude) {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { showClaude.toggle() }
                }
                IconButton(icon: "gearshape", help: "Settings (⌘,)") { openSettings() }
            }
            .padding(.leading, 84)
            HStack(spacing: 12) {
                TabBar(selection: $store.selectedTab)
                Spacer(minLength: 8)
                LiveScreenChip()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background {
            ZStack {
                Rectangle().fill(Color.black.opacity(0.25))
                DotGridField(trigger: store.networkPulse)
                    .mask(LinearGradient(colors: [.black, .black.opacity(0.2)], startPoint: .top, endPoint: .bottom))
            }
            .gesture(WindowDragGesture())
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.stroke).frame(height: 1) }
    }
}

struct ConnectionBadge: View {
    @Environment(InspectorStore.self) private var store

    private var color: Color {
        switch store.state {
        case .connected: Theme.green
        case .connecting: Theme.yellow
        case .searching: Theme.blue
        case .disconnected: Theme.red
        }
    }

    private var subtitle: String {
        switch store.state {
        case .connected: store.connectedTarget?.appId ?? "Connected"
        case .connecting: "Connecting…"
        case .searching: store.targets.isEmpty ? "Looking for Metro on :\(store.port)…" : "Choose a target"
        case .disconnected(let reason): reason
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            PulseOrb(color: color, size: 9)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("RN Inspector")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.accent)
                }
                .fixedSize()
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.text3)
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            .frame(minWidth: 160, alignment: .leading)
            Menu {
                if store.targets.isEmpty { Text("No debuggable apps found") }
                ForEach(store.targets) { t in
                    Button {
                        store.connect(t)
                    } label: {
                        Text(t.title)
                        Text(t.description ?? "")
                    }
                }
                Divider()
                Button("Refresh Targets") { Task { await store.refreshTargets() } }
                if store.state == .connected || store.state == .connecting {
                    Button("Disconnect") { store.disconnect() }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "iphone.gen3")
                    Text(store.connectedTarget?.displayName ?? "Select device")
                        .lineLimit(1)
                }
                .font(.system(size: 11.5, weight: .medium))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.06)))
            .overlay(Capsule().stroke(Theme.stroke))
            .fixedSize()
        }
        .animation(.spring(response: 0.4), value: store.state)
    }
}

struct StatsStrip: View {
    @Environment(InspectorStore.self) private var store

    var body: some View {
        HStack(spacing: 18) {
            StatTile(label: "Logs", value: "\(store.logs.count)", numeric: Double(store.logs.count), color: Theme.text1)
            StatTile(label: "Requests", value: "\(store.requests.count)", numeric: Double(store.requests.count), color: Theme.blue)
            StatTile(label: "Errors", value: "\(store.errorCount)", numeric: Double(store.errorCount),
                     color: store.errorCount > 0 ? Theme.red : Theme.text2)
            StatTile(label: "Avg API", value: Fmt.ms(store.averageMs), numeric: store.averageMs ?? 0,
                     color: Theme.duration(store.averageMs))
            StatTile(label: "Screens", value: "\(store.visits.count)", numeric: Double(store.visits.count), color: Theme.orange)
        }
    }
}

struct StatTile: View {
    let label: String
    let value: String
    let numeric: Double
    let color: Color

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .contentTransition(.numericText(value: numeric))
                .animation(.spring(response: 0.45, dampingFraction: 0.7), value: numeric)
            Text(label.uppercased())
                .font(.system(size: 8.5, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(Theme.text3)
        }
    }
}

struct TabBar: View {
    @Environment(InspectorStore.self) private var store
    @Binding var selection: AppTab
    @Namespace private var ns

    private func badge(_ tab: AppTab) -> Int {
        switch tab {
        case .console: store.logs.count
        case .network: store.requests.count
        case .journey: store.visits.count
        case .layout: store.layout?.flat.filter { $0.kind == .lib && $0.isPublic }.count ?? 0
        }
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(AppTab.allCases.enumerated()), id: \.element) { index, tab in
                let selected = selection == tab
                Button {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { selection = tab }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.icon)
                        Text(tab.rawValue)
                        let b = badge(tab)
                        if b > 0 {
                            Text("\(b)")
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText(value: Double(b)))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.white.opacity(selected ? 0.25 : 0.08)))
                                .animation(.spring(response: 0.4), value: b)
                        }
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(selected ? .white : Theme.text2)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background {
                        if selected {
                            Capsule()
                                .fill(Theme.accent)
                                .matchedGeometryEffect(id: "pill", in: ns)
                                .shadow(color: Theme.red.opacity(0.45), radius: 10, y: 2)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.white.opacity(0.05)))
        .overlay(Capsule().stroke(Theme.stroke))
    }
}

struct LiveScreenChip: View {
    @Environment(InspectorStore.self) private var store

    var body: some View {
        ZStack {
            if let v = store.currentVisit, v.isLive {
                HStack(spacing: 7) {
                    Image(systemName: "location.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.orange)
                        .symbolEffect(.pulse)
                    breadcrumb(v)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Theme.orange.opacity(0.08)))
                .overlay(Capsule().stroke(Theme.orange.opacity(0.25)))
                .id(v.id)
                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                        removal: .move(edge: .top).combined(with: .opacity)))
                .onTapGesture {
                    withAnimation(.spring(response: 0.4)) {
                        store.selectedVisitID = v.id
                        store.selectedTab = .journey
                    }
                }
                .help("Current screen. Click to open its journey")
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.75), value: store.currentVisit?.id)
        .clipped()
    }

    private func breadcrumb(_ v: ScreenVisit) -> Text {
        let parents = v.path.dropLast()
        var t = Text("")
        if !parents.isEmpty {
            t = Text(parents.joined(separator: " › ") + " › ").foregroundColor(Theme.text3)
        }
        return t + Text(v.name).foregroundColor(Theme.text1).bold()
    }
}

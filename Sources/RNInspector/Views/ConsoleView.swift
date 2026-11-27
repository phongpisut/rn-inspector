import SwiftUI

struct ConsoleView: View {
    @Environment(InspectorStore.self) private var store
    @Environment(ClaudeAgent.self) private var agent
    @AppStorage("showClaude") private var showClaude = true
    @State private var search = ""
    @State private var levels: Set<LogLevel> = Set(LogLevel.allCases)
    @State private var selection: Set<Int> = []
    @State private var autoScroll = true

    private var filtered: [LogEntry] {
        store.logs.filter { e in
            if e.isMarker { return search.isEmpty }
            return levels.contains(e.level) && (search.isEmpty || e.text.localizedCaseInsensitiveContains(search)
                || (e.screen?.localizedCaseInsensitiveContains(search) ?? false))
        }
    }

    private var selectedEntries: [LogEntry] { store.logs.filter { selection.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            if store.logs.isEmpty {
                EmptyState(icon: "terminal", title: "Waiting for console output",
                           subtitle: "Logs from console.log / warn / error appear here as soon as the app is connected.")
            } else {
                VSplitView {
                    logList.frame(minHeight: 200)
                    if selectedEntries.count == 1, let e = selectedEntries.first {
                        LogDetail(entry: e) { ask(about: [e]) }
                            .frame(minHeight: 140, idealHeight: 240)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
        }
    }

    private var filterBar: some View {
        let counts = Dictionary(grouping: store.logs.filter { !$0.isMarker }, by: \.level).mapValues(\.count)
        return HStack(spacing: 8) {
            SearchField(text: $search, prompt: "Filter logs or screens")
                .frame(minWidth: 160)
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(LogLevel.allCases) { level in
                    LevelChip(level: level, count: counts[level] ?? 0, on: levels.contains(level)) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                            if levels.contains(level) { levels.remove(level) } else { levels.insert(level) }
                        }
                    }
                }
            }
            .frame(minWidth: 120)
            Spacer(minLength: 0)
            IconButton(icon: autoScroll ? "arrow.down.to.line.compact" : "pause", help: "Auto-scroll", active: autoScroll) {
                autoScroll.toggle()
            }
            if !selection.isEmpty {
                CopyButton(title: "Copy \(selection.count)") { selectedEntries.map(Export.logLine).joined(separator: "\n") }
                    .transition(.scale.combined(with: .opacity))
                PillButton(title: "Ask Claude", icon: "sparkles", prominent: true) { ask(about: selectedEntries) }
                    .transition(.scale.combined(with: .opacity))
            }
            CopyButton(title: "Copy visible") { filtered.map(Export.logLine).joined(separator: "\n") }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: selection.isEmpty)
    }

    private var logList: some View {
        ScrollViewReader { proxy in
            List(filtered, selection: $selection) { entry in
                LogRow(entry: entry)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 1, leading: 8, bottom: 1, trailing: 8))
                    .contextMenu {
                        Button("Copy") { copyToPasteboard(entry.text) }
                        Button("Copy with timestamp") { copyToPasteboard(Export.logLine(entry)) }
                        if selection.count > 1 {
                            Button("Copy \(selection.count) selected") { copyToPasteboard(selectedEntries.map(Export.logLine).joined(separator: "\n")) }
                        }
                        Divider()
                        Button("Ask Claude about this") { ask(about: selection.contains(entry.id) ? selectedEntries : [entry]) }
                    }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 18)
            .onCopyCommand {
                [NSItemProvider(object: selectedEntries.map(Export.logLine).joined(separator: "\n") as NSString)]
            }
            .onChange(of: store.logs.count) {
                guard autoScroll, let last = filtered.last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }

    private func ask(about entries: [LogEntry]) {
        let text = entries.map(Export.logLine).joined(separator: "\n")
        agent.attach(entries.count == 1 ? "Log entry" : "\(entries.count) log entries", icon: "terminal", content: text)
        withAnimation(.spring(response: 0.4)) { showClaude = true }
    }
}

struct LevelChip: View {
    let level: LogLevel
    let count: Int
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: level.icon).font(.system(size: 9, weight: .bold))
                Text(level.label)
                Text("\(count)")
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(count)))
                    .animation(.spring(response: 0.4), value: count)
                    .foregroundStyle(on ? level.color.opacity(0.8) : Theme.text3)
            }
            .lineLimit(1)
            .fixedSize()
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(on ? level.color : Theme.text3)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(Capsule().fill(on ? level.color.opacity(0.12) : Color.white.opacity(0.03)))
            .overlay(Capsule().stroke(on ? level.color.opacity(0.35) : Theme.stroke))
            .scaleEffect(on ? 1 : 0.96)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct LogRow: View {
    let entry: LogEntry

    var body: some View {
        if entry.isMarker {
            HStack(spacing: 10) {
                Rectangle().fill(Theme.accent).frame(height: 1).opacity(0.5)
                Text(entry.text.uppercased())
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(1.3)
                    .foregroundStyle(Theme.orange)
                Text(Fmt.shortTime.string(from: entry.date)).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(Theme.text3)
                Rectangle().fill(Theme.accent).frame(height: 1).opacity(0.5)
            }
            .padding(.vertical, 6)
            .staggerIn(enabled: entry.isFresh)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(Fmt.time.string(from: entry.date))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.text3)
                Image(systemName: entry.level.icon)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(entry.level.color)
                    .frame(width: 13)
                Text(entry.text)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(textColor)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let s = entry.screen { ScreenTag(name: s) }
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 6).fill(rowTint))
            .overlay(alignment: .leading) {
                if entry.level == .error || entry.level == .warn {
                    Capsule().fill(entry.level.color).frame(width: 2.5).padding(.vertical, 2)
                }
            }
            .staggerIn(enabled: entry.isFresh)
        }
    }

    private var textColor: Color {
        switch entry.level {
        case .error: Color(hex: 0xFFB4BC)
        case .warn: Color(hex: 0xFFE3A3)
        case .debug: Theme.text2
        default: Theme.text1
        }
    }

    private var rowTint: Color {
        switch entry.level {
        case .error: Theme.red.opacity(0.08)
        case .warn: Theme.yellow.opacity(0.05)
        default: .clear
        }
    }
}

struct LogDetail: View {
    let entry: LogEntry
    let onAsk: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: entry.level.icon).foregroundStyle(entry.level.color)
                Text(entry.level.label).font(.system(size: 12, weight: .bold)).foregroundStyle(entry.level.color)
                Text(Fmt.time.string(from: entry.date)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text3)
                if let s = entry.screen { ScreenTag(name: s) }
                Spacer()
                CopyButton(title: "Copy") { entry.text }
                CopyButton(title: "Copy line", icon: "text.line.first.and.arrowtriangle.forward") { Export.logLine(entry) }
                PillButton(title: "Ask Claude", icon: "sparkles", prominent: true, action: onAsk)
            }
            CodeTextView(text: Fmt.pretty(entry.text))
                .glassCard(cornerRadius: 10)
        }
        .padding(12)
        .background(Color.black.opacity(0.2))
    }
}

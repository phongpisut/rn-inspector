import SwiftUI

struct ClaudePanel: View {
    @Environment(ClaudeAgent.self) private var agent
    @Environment(InspectorStore.self) private var store
    @FocusState private var inputFocused: Bool

    var body: some View {
        @Bindable var agent = agent
        VStack(spacing: 0) {
            ClaudeHeader()
            Rectangle().fill(Theme.stroke).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if agent.messages.isEmpty {
                            ClaudeWelcome().padding(.top, 30)
                        }
                        ForEach(agent.messages) { m in
                            MessageBubble(message: m, running: agent.isRunning && m.id == agent.messages.last?.id)
                                .id(m.id)
                                .staggerIn()
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(14)
                }
                .onChange(of: agent.scrollTick) { proxy.scrollTo("bottom", anchor: .bottom) }
                .onChange(of: agent.messages.count) {
                    withAnimation(.spring(response: 0.4)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            composer(draft: $agent.draft)
        }
        .background(Color.black.opacity(0.25))
        .onChange(of: agent.focusTick) { inputFocused = true }
        .onAppear { agent.loadSessions() }
    }

    private func composer(draft: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !agent.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(agent.attachments) { a in
                            AttachmentChip(attachment: a) { agent.remove(a) }
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                AttachMenu()
                TextField("Ask Claude about logs, requests or screens…", text: draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...8)
                    .focused($inputFocused)
                    .onSubmit { agent.send() }
                    .padding(.vertical, 4)
                SendButton(running: agent.isRunning, enabled: !agent.draft.trimmingCharacters(in: .whitespaces).isEmpty) {
                    agent.isRunning ? agent.stop() : agent.send()
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(inputFocused ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.stroke), lineWidth: inputFocused ? 1.3 : 1)
        )
        .shadow(color: inputFocused ? Theme.red.opacity(0.2) : .clear, radius: 14)
        .animation(.spring(response: 0.35), value: inputFocused)
        .padding(12)
    }
}

struct ClaudeHeader: View {
    @Environment(ClaudeAgent.self) private var agent

    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    var body: some View {
        HStack(spacing: 10) {
            ClaudeAvatar(spinning: agent.isRunning)
            VStack(alignment: .leading, spacing: 1) {
                Text("Claude").font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(Theme.text1)
                Text(agent.resumedTitle.map { "↻ \($0)" } ?? (agent.sessionID == nil ? "New conversation" : "Conversation in progress"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.text3)
                    .lineLimit(1)
            }
            Spacer()
            Menu {
                Button("New conversation", systemImage: "plus.bubble") { agent.newConversation() }
                Divider()
                Section("Continue an existing Claude Code session") {
                    if agent.sessions.isEmpty { Text("No sessions found for \(agent.workDir)") }
                    ForEach(agent.sessions) { s in
                        Button {
                            agent.resume(s)
                        } label: {
                            Text(s.title)
                            Text(Self.relative.localizedString(for: s.modified, relativeTo: Date()))
                        }
                    }
                }
                Divider()
                Button("Refresh sessions", systemImage: "arrow.clockwise") { agent.loadSessions() }
            } label: {
                Image(systemName: "clock.arrow.circlepath")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Resume an existing Claude session")
            IconButton(icon: "square.and.pencil", help: "New conversation") { agent.newConversation() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

struct ClaudeAvatar: View {
    var spinning: Bool
    var size: CGFloat = 28

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !spinning)) { ctx in
            let a = spinning ? ctx.date.timeIntervalSinceReferenceDate * 220 : 0
            ZStack {
                Circle().fill(Theme.claude.opacity(0.16))
                Circle().strokeBorder(
                    AngularGradient(colors: [Theme.orange, Theme.red, Theme.purple, Theme.orange.opacity(0.2), Theme.orange],
                                    center: .center, angle: .degrees(a)),
                    lineWidth: 1.6)
                Image(systemName: "sparkle")
                    .font(.system(size: size * 0.46, weight: .bold))
                    .foregroundStyle(Theme.claude)
                    .rotationEffect(.degrees(a / 3))
                    .scaleEffect(spinning ? 1 + 0.08 * sin(a / 40) : 1)
            }
            .frame(width: size, height: size)
        }
    }
}

struct ClaudeWelcome: View {
    @Environment(ClaudeAgent.self) private var agent
    @Environment(InspectorStore.self) private var store

    var body: some View {
        VStack(spacing: 16) {
            ClaudeAvatar(spinning: true, size: 58)
            VStack(spacing: 6) {
                Text("Ask about what your app is doing")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.text1)
                Text("Attach logs, requests or a whole screen journey. Claude can also read the source in \((agent.workDir as NSString).lastPathComponent).")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.text3)
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: 8) {
                Suggestion(icon: "exclamationmark.bubble", text: "Why are these errors happening?", index: 0) {
                    agent.attach("Recent errors", icon: "exclamationmark.triangle", content: store.recentErrorsContext())
                    agent.ask("Look at the recent errors and failed requests. What is going wrong and where in the code should I look?")
                }
                Suggestion(icon: "map", text: "Explain the API flow of the current screen", index: 1) {
                    guard let v = store.currentVisit else { return }
                    agent.attach("Screen: \(v.name)", icon: "map", content: store.context(for: v))
                    agent.ask("Walk me through the API calls this screen makes, in order. Anything redundant, slow or suspicious?")
                }
                Suggestion(icon: "tortoise", text: "Which API calls are slowest?", index: 2) {
                    agent.attach("All requests", icon: "arrow.up.arrow.down", content: store.requestsSummaryContext())
                    agent.ask("Which API calls are the slowest or called too often? Suggest what to optimize.")
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
    }
}

struct Suggestion: View {
    let icon: String
    let text: String
    let index: Int
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(Theme.orange).frame(width: 18)
                Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text1)
                Spacer()
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.text3)
                    .offset(x: hover ? 2 : 0, y: hover ? -2 : 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .glassCard(cornerRadius: 10, highlighted: hover)
            .scaleEffect(hover ? 1.02 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { hover = h } }
        .staggerIn(index + 2, step: 0.08)
    }
}

struct AttachMenu: View {
    @Environment(ClaudeAgent.self) private var agent
    @Environment(InspectorStore.self) private var store

    var body: some View {
        Menu {
            Button("Current screen journey", systemImage: "map") {
                if let v = store.currentVisit { agent.attach("Screen: \(v.name)", icon: "map", content: store.context(for: v)) }
            }
            .disabled(store.currentVisit == nil)
            Button("Selected request", systemImage: "arrow.up.arrow.down") {
                if let r = store.request(store.selectedRequestID) {
                    agent.attach("\(r.method) \(r.path)", icon: "arrow.up.arrow.down", content: Export.markdown(r, bodyLimit: 12_000))
                }
            }
            .disabled(store.selectedRequestID == nil)
            Button("Recent errors", systemImage: "exclamationmark.triangle") {
                agent.attach("Recent errors", icon: "exclamationmark.triangle", content: store.recentErrorsContext())
            }
            Button("Last 100 logs", systemImage: "terminal") {
                agent.attach("Last 100 logs", icon: "terminal", content: store.recentLogsContext(100))
            }
            Button("All requests (summary)", systemImage: "list.bullet") {
                agent.attach("All requests", icon: "list.bullet", content: store.requestsSummaryContext())
            }
        } label: {
            Image(systemName: "paperclip").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text2)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.bottom, 4)
        .help("Attach context")
    }
}

struct AttachmentChip: View {
    let attachment: ClaudeAgent.Attachment
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: attachment.icon).font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.orange)
            Text(attachment.title).font(.system(size: 11, weight: .medium)).lineLimit(1).frame(maxWidth: 200)
            Text(Fmt.bytes(attachment.content.utf8.count)).font(.system(size: 9.5)).foregroundStyle(Theme.text3)
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.text3)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(Theme.orange.opacity(0.1)))
        .overlay(Capsule().stroke(Theme.orange.opacity(0.3)))
    }
}

struct SendButton: View {
    let running: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(running || enabled ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white.opacity(0.08)))
                Image(systemName: running ? "stop.fill" : "arrow.up")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 28, height: 28)
            .shadow(color: enabled || running ? Theme.red.opacity(0.4) : .clear, radius: 8)
            .scaleEffect(enabled || running ? 1 : 0.9)
        }
        .buttonStyle(.plain)
        .disabled(!running && !enabled)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: enabled)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: running)
    }
}

struct MessageBubble: View {
    let message: ClaudeAgent.Message
    let running: Bool

    var body: some View {
        if message.role == .user {
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 6) {
                    if !message.attachmentTitles.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(message.attachmentTitles, id: \.self) { t in
                                Label(t, systemImage: "paperclip")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Theme.text2)
                                    .lineLimit(1)
                            }
                        }
                    }
                    Text(message.text)
                        .font(.system(size: 13))
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14, bottomTrailingRadius: 4, topTrailingRadius: 14)
                                .fill(LinearGradient(colors: [Theme.red.opacity(0.85), Theme.orange.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        )
                }
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                ClaudeAvatar(spinning: running, size: 24)
                VStack(alignment: .leading, spacing: 8) {
                    if !message.tools.isEmpty {
                        FlowTools(tools: message.tools, running: running)
                    }
                    if message.text.isEmpty && running {
                        TypingDots()
                    } else {
                        MarkdownText(text: message.text)
                            .foregroundStyle(message.isError ? Color(hex: 0xFFB4BC) : Theme.text1)
                    }
                    if !running && !message.text.isEmpty {
                        HStack(spacing: 8) {
                            CopyButton(title: "Copy") { message.text }
                            if let meta = message.meta, !meta.isEmpty {
                                Text(meta).font(.system(size: 10)).foregroundStyle(Theme.text3)
                            }
                        }
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct FlowTools: View {
    let tools: [String]
    let running: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(tools.enumerated()), id: \.offset) { i, t in
                HStack(spacing: 6) {
                    Image(systemName: "wrench.and.screwdriver.fill").font(.system(size: 9))
                    Text(t).font(.system(size: 10.5, weight: .medium, design: .monospaced)).lineLimit(1)
                    if running && i == tools.count - 1 { ProgressView().controlSize(.mini) }
                }
                .foregroundStyle(Theme.text2)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.05)))
                .staggerIn()
            }
        }
    }
}

/// Lightweight markdown: fenced code blocks get their own copyable box, prose uses inline markdown.
struct MarkdownText: View {
    let text: String

    enum Block { case prose(String), code(String, String) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let s):
                    Text(Self.attributed(s))
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .code(let lang, let code):
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(lang.isEmpty ? "code" : lang).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.text3)
                            Spacer()
                            CopyButton(title: "Copy") { code }.scaleEffect(0.9)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.04))
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(code)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(Theme.text1)
                                .textSelection(.enabled)
                                .padding(10)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.stroke))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    static func blocks(_ text: String) -> [Block] {
        var out: [Block] = []
        var prose: [Substring] = [], code: [Substring] = []
        var lang = ""
        var inCode = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if inCode {
                    out.append(.code(lang, code.joined(separator: "\n")))
                    code = []
                } else {
                    let p = prose.joined(separator: "\n").trimmingCharacters(in: .newlines)
                    if !p.isEmpty { out.append(.prose(p)) }
                    prose = []
                    lang = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "```", with: "")
                }
                inCode.toggle()
            } else if inCode {
                code.append(line)
            } else {
                prose.append(line)
            }
        }
        if inCode { out.append(.code(lang, code.joined(separator: "\n"))) }
        let p = prose.joined(separator: "\n").trimmingCharacters(in: .newlines)
        if !p.isEmpty { out.append(.prose(p)) }
        return out
    }

    static func attributed(_ s: String) -> AttributedString {
        let lines = s.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let trimmed = line.drop(while: { $0 == " " })
            if trimmed.hasPrefix("#") {
                let title = trimmed.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                return title.isEmpty ? "" : "**\(title)**"
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                return String(repeating: " ", count: line.count - trimmed.count) + "• " + trimmed.dropFirst(2)
            }
            return String(line)
        }
        let joined = lines.joined(separator: "\n")
        return (try? AttributedString(markdown: joined, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(joined)
    }
}

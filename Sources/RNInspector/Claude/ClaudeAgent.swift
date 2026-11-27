import Foundation
import SwiftUI

/// Talks to the local Claude Code CLI (`claude -p … --output-format stream-json`).
/// Can start a fresh conversation or continue (fork) an existing Claude Code session from the project.
@MainActor
@Observable
final class ClaudeAgent {
    enum Role { case user, assistant }

    struct Message: Identifiable {
        let id = UUID()
        let role: Role
        var text: String
        var attachmentTitles: [String] = []
        var tools: [String] = []
        var meta: String?
        var isError = false
    }

    struct Attachment: Identifiable, Hashable {
        let id = UUID()
        let title: String
        let icon: String
        let content: String
    }

    struct SessionInfo: Identifiable, Hashable, Sendable {
        let id: String
        let title: String
        let modified: Date
    }

    var messages: [Message] = []
    var attachments: [Attachment] = []
    var draft = ""
    var isRunning = false
    var sessionID: String?
    var resumedTitle: String?
    var sessions: [SessionInfo] = []
    /// Bumped while streaming so the chat can follow the bottom.
    var scrollTick = 0
    /// Bumped to ask the composer to take focus.
    var focusTick = 0

    @ObservationIgnored private var needsFork = false
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var sawDeltas = false
    @ObservationIgnored private var needsSeparator = false
    @ObservationIgnored private var gotResult = false
    @ObservationIgnored private var stderrBuffer = LineBuffer()
    @ObservationIgnored private static var cachedExecutable: String?

    /// No project is assumed: users pick their own folder in Settings → Claude.
    static let defaultWorkDir: String = NSHomeDirectory()

    /// Optional alternate Claude config dir (`CLAUDE_CONFIG_DIR`) so a user can plug in a different Claude account/profile.
    nonisolated static var configDir: String? {
        let s = (UserDefaults.standard.string(forKey: "claudeConfigDir") ?? "").trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : (s as NSString).expandingTildeInPath
    }

    var workDir: String {
        let s = UserDefaults.standard.string(forKey: "claudeWorkDir") ?? ""
        return s.isEmpty ? Self.defaultWorkDir : s
    }

    var model: String { UserDefaults.standard.string(forKey: "claudeModel") ?? "" }

    private static let systemPrompt = """
    You are helping a developer debug a React Native app from the "RN Inspector" macOS tool. \
    Messages may include <context> blocks captured live from the running app: console logs, network requests \
    (headers, bodies, timings) and screen journeys (which screen called which APIs, in order, with durations). \
    Ground your answers in that data, cite specific requests/log lines, and when relevant look up the source code \
    in the working directory. Be concise and practical.
    """

    // MARK: - Conversation control

    func newConversation() {
        stop()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            messages = []
            sessionID = nil
            resumedTitle = nil
            needsFork = false
        }
    }

    func resume(_ s: SessionInfo) {
        stop()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            sessionID = s.id
            resumedTitle = s.title
            needsFork = true
            messages = [Message(role: .assistant, text: "Continuing **\(s.title)**.\nThis conversation forks that session, so Claude keeps its context and the original session is left untouched.")]
        }
    }

    func attach(_ title: String, icon: String, content: String) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
            attachments.removeAll { $0.title == title }
            attachments.append(Attachment(title: title, icon: icon, content: content))
        }
        focusTick += 1
    }

    func remove(_ a: Attachment) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { attachments.removeAll { $0.id == a.id } }
    }

    func ask(_ question: String) {
        draft = question
        send()
    }

    func send() {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isRunning else { return }
        var prompt = ""
        if !attachments.isEmpty {
            prompt += "Context captured from the running React Native app:\n\n"
            for a in attachments { prompt += "<context title=\"\(a.title)\">\n\(a.content)\n</context>\n\n" }
        }
        prompt += question
        withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) {
            messages.append(Message(role: .user, text: question, attachmentTitles: attachments.map(\.title)))
            messages.append(Message(role: .assistant, text: ""))
            attachments = []
            draft = ""
        }
        run(prompt: prompt)
    }

    func stop() {
        guard let p = process else { return }
        process = nil
        if p.isRunning { p.terminate() }
        isRunning = false
        updateLast { m in
            if m.text.isEmpty { m.text = "_Stopped._" }
            m.meta = "Stopped"
        }
    }

    // MARK: - Process

    private func run(prompt: String) {
        guard let exe = Self.findClaude() else {
            updateLast { m in
                m.text = "Couldn't find the `claude` CLI. Install Claude Code, set the CLI path in Settings → Claude, or make sure `claude` is in your login shell PATH. Then sign in with `claude /login` (Settings → Claude → Sign in)."
                m.isError = true
            }
            return
        }
        var args = ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                    "--append-system-prompt", Self.systemPrompt,
                    "--allowedTools", "Read,Grep,Glob"]
        if !model.isEmpty { args += ["--model", model] }
        if let sid = sessionID {
            args += ["--resume", sid]
            if needsFork { args.append("--fork-session") }
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: workDir)
        var env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        // Auth is whatever the user's own `claude` CLI is signed in with (OAuth login in Keychain, or their env/API key).
        // This app never reads, stores or forwards credentials; a profile dir only selects which login the CLI uses.
        if let dir = Self.configDir { env["CLAUDE_CONFIG_DIR"] = dir }
        p.environment = env

        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = errPipe

        let lines = LineBuffer()
        stderrBuffer = LineBuffer()
        let errBuf = stderrBuffer
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            let complete = lines.append(data)
            guard !complete.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { complete.forEach { self?.handleLine($0) } }
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            _ = errBuf.append(data)
        }
        p.terminationHandler = { [weak self] proc in
            let status = proc.terminationStatus
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                MainActor.assumeIsolated { self?.finished(proc, status: status) }
            }
        }

        sawDeltas = false
        needsSeparator = false
        gotResult = false
        do {
            try p.run()
        } catch {
            updateLast { m in
                m.text = "Failed to start claude: \(error.localizedDescription)"
                m.isError = true
            }
            return
        }
        process = p
        isRunning = true
        let data = Data(prompt.utf8)
        DispatchQueue.global(qos: .userInitiated).async {
            inPipe.fileHandleForWriting.write(data)
            try? inPipe.fileHandleForWriting.close()
        }
    }

    private func finished(_ proc: Process, status: Int32) {
        guard process === proc || process == nil else { return }
        if process === proc { process = nil }
        isRunning = false
        if !gotResult, status != 0 {
            let err = stderrBuffer.allText.trimmingCharacters(in: .whitespacesAndNewlines)
            updateLast { m in
                if m.text.isEmpty || m.text == "_Stopped._" {
                    m.text = err.isEmpty ? "claude exited with status \(status)." : "```\n\(err)\n```"
                    m.isError = true
                }
            }
        }
    }

    private func handleLine(_ line: String) {
        guard let data = line.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = o["type"] as? String else { return }
        switch type {
        case "system":
            if let sid = o["session_id"] as? String { sessionID = sid }
        case "stream_event":
            guard let ev = o["event"] as? [String: Any], let evType = ev["type"] as? String else { return }
            switch evType {
            case "message_start":
                if let last = messages.last, !last.text.isEmpty { needsSeparator = true }
            case "content_block_start":
                if let block = ev["content_block"] as? [String: Any], block["type"] as? String == "tool_use" {
                    let name = block["name"] as? String ?? "tool"
                    updateLast { $0.tools.append(name) }
                }
            case "content_block_delta":
                if let delta = ev["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                   let text = delta["text"] as? String {
                    sawDeltas = true
                    appendText(text)
                }
            default: break
            }
        case "assistant":
            guard let msg = o["message"] as? [String: Any], let content = msg["content"] as? [[String: Any]] else { return }
            for block in content {
                switch block["type"] as? String {
                case "text":
                    if !sawDeltas, let t = block["text"] as? String { appendText(t) }
                case "tool_use":
                    let name = block["name"] as? String ?? "tool"
                    let input = block["input"] as? [String: Any] ?? [:]
                    let detail = (input["file_path"] as? String).map { ($0 as NSString).lastPathComponent }
                        ?? (input["pattern"] as? String) ?? (input["path"] as? String).map { ($0 as NSString).lastPathComponent }
                    let label = detail.map { "\(name) · \($0)" } ?? name
                    updateLast { m in
                        if let i = m.tools.lastIndex(of: name) { m.tools[i] = label } else { m.tools.append(label) }
                    }
                default: break
                }
            }
        case "result":
            gotResult = true
            if let sid = o["session_id"] as? String { sessionID = sid }
            needsFork = false
            let isError = o["is_error"] as? Bool ?? false
            let result = o["result"] as? String
            var meta: [String] = []
            if let ms = InspectorStore.num(o["duration_ms"]) { meta.append(Fmt.ms(ms)) }
            if let cost = InspectorStore.num(o["total_cost_usd"]) { meta.append(String(format: "$%.4f", cost)) }
            updateLast { m in
                if m.text.isEmpty, let result { m.text = result }
                m.isError = isError
                m.meta = meta.joined(separator: " · ")
            }
            isRunning = false
            loadSessions()
        default: break
        }
    }

    private func appendText(_ t: String) {
        updateLast { m in
            if self.needsSeparator {
                m.text += "\n\n"
                self.needsSeparator = false
            }
            m.text += t
        }
        scrollTick &+= 1
    }

    private func updateLast(_ f: (inout Message) -> Void) {
        guard !messages.isEmpty, messages[messages.count - 1].role == .assistant else { return }
        f(&messages[messages.count - 1])
    }

    // MARK: - Sessions

    func loadSessions() {
        let dir = Self.projectDir(for: workDir)
        Task.detached(priority: .utility) {
            let list = Self.scanSessions(dir)
            await MainActor.run { self.sessions = list }
        }
    }

    nonisolated static func projectDir(for path: String) -> URL {
        let encoded = path.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ".", with: "-")
        return URL(fileURLWithPath: Self.configDir ?? NSHomeDirectory() + "/.claude").appendingPathComponent("projects/\(encoded)")
    }

    nonisolated static func scanSessions(_ dir: URL) -> [SessionInfo] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        let dated: [(URL, Date)] = files.filter { $0.pathExtension == "jsonl" }.compactMap { url in
            let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return d.map { (url, $0) }
        }
        return dated.sorted { $0.1 > $1.1 }.prefix(25).map { url, date in
            SessionInfo(id: url.deletingPathExtension().lastPathComponent, title: sessionTitle(url) ?? "Untitled session", modified: date)
        }
    }

    nonisolated private static func sessionTitle(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let data = (try? h.read(upToCount: 256 * 1024)) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        func clean(_ s: String) -> String {
            let one = s.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            return one.count > 70 ? String(one.prefix(70)) + "…" : one
        }
        var firstUser: String?
        for line in text.split(separator: "\n") {
            guard let d = line.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            let type = o["type"] as? String
            if type == "summary" || type == "custom-title" || type == "ai-title",
               let t = (o["summary"] ?? o["customTitle"] ?? o["title"] ?? o["aiTitle"]) as? String, !t.isEmpty {
                return clean(t)
            }
            if firstUser == nil, type == "user", let msg = o["message"] as? [String: Any] {
                if let c = msg["content"] as? String, !c.hasPrefix("<") {
                    firstUser = clean(c)
                } else if let arr = msg["content"] as? [[String: Any]],
                          let t = arr.first(where: { $0["type"] as? String == "text" })?["text"] as? String,
                          !t.hasPrefix("<") {
                    firstUser = clean(t)
                }
            }
        }
        return firstUser
    }

    static func findClaude() -> String? {
        if let custom = UserDefaults.standard.string(forKey: "claudeCLIPath"), !custom.isEmpty {
            let path = (custom as NSString).expandingTildeInPath
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        if let c = cachedExecutable { return c }
        let home = NSHomeDirectory()
        let candidates = ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                          "\(home)/.claude/local/claude", "\(home)/.npm-global/bin/claude"]
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            cachedExecutable = found
            return found
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "command -v claude"]
        let pipe = Pipe()
        p.standardOutput = pipe
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        cachedExecutable = out.isEmpty ? nil : out
        return cachedExecutable
    }
}

/// Thread-safe accumulator that splits a byte stream into lines.
final class LineBuffer: @unchecked Sendable {
    private var buffer = Data()
    private var all = Data()
    private let lock = NSLock()

    func append(_ data: Data) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        all.append(data)
        if all.count > 200_000 { all = all.suffix(100_000) }
        buffer.append(data)
        var lines: [String] = []
        while let nl = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<nl]
            buffer = Data(buffer[buffer.index(after: nl)...])
            if !lineData.isEmpty { lines.append(String(decoding: lineData, as: UTF8.self)) }
        }
        return lines
    }

    var allText: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: all, as: UTF8.self)
    }
}

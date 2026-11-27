import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(ClaudeAgent.self) private var agent
    @Environment(InspectorStore.self) private var store
    @AppStorage("metroPort") private var port = 8081
    @AppStorage("autoConnect") private var autoConnect = true
    @AppStorage("claudeWorkDir") private var workDir = ""
    @AppStorage("claudeModel") private var model = ""
    @AppStorage("claudeCLIPath") private var cliPath = ""
    @AppStorage("claudeConfigDir") private var configDir = ""
    @AppStorage("layoutLibraries") private var libraries = ""
    @AppStorage("catalogPath") private var catalogPath = ""

    var body: some View {
        Form {
            Section("Metro") {
                TextField("Port", value: $port, format: .number.grouping(.never))
                Toggle("Auto-connect to the first debuggable app", isOn: $autoConnect)
            }
            Section("Layout") {
                TextField("Component libraries", text: $libraries, prompt: Text("from catalog, e.g. @scope/components"))
                Text("Comma-separated packages whose components are mapped by identity (v1 = src/index.js, v2 = src/v2.js).")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Component mapping") {
                    HStack {
                        Text(store.catalog?.summary ?? "none loaded")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Load JSON…") { store.loadCatalogJSON() }
                        if store.catalog != nil {
                            Button("Reveal") {
                                if let p = ComponentCatalog.currentPath {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
                                }
                            }
                            Button("Unload") { store.unloadCatalog() }
                        }
                    }
                }
                if !catalogPath.isEmpty {
                    Text(catalogPath).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if let msg = store.catalogMessage {
                    Text(msg).font(.caption).foregroundStyle(store.catalog == nil ? .red : .secondary)
                }
                Text("Nothing is bundled or loaded by default. The file stays where it is; only its path is remembered.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Credits") {
                LabeledContent("Author", value: "Phongpisut")
            }
            Section("Claude") {
                HStack {
                    TextField("Working directory", text: $workDir, prompt: Text(ClaudeAgent.defaultWorkDir))
                    Button("Choose…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        if panel.runModal() == .OK, let url = panel.url { workDir = url.path }
                    }
                }
                Text("Claude runs from this folder so it can read your code, and existing sessions are listed from it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Model (optional)", text: $model, prompt: Text("default, e.g. sonnet or opus"))
                TextField("Claude CLI path (optional)", text: $cliPath, prompt: Text("auto-detected"))
                TextField("Claude profile dir (optional)", text: $configDir, prompt: Text("~/.claude, or another account's CLAUDE_CONFIG_DIR"))
                Text("RN Inspector never handles credentials. It runs your own `claude` CLI, so it uses whichever account that CLI is signed in to. Point the profile dir at another config folder to use a different account.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Sign in…") {
                    // Shell-quote (tilde already expanded), then escape for the AppleScript string literal.
                    func sh(_ v: String) -> String { "'" + v.replacingOccurrences(of: "'", with: "'\\''") + "'" }
                    let dir = ClaudeAgent.configDir.map { "CLAUDE_CONFIG_DIR=\(sh($0)) " } ?? ""
                    let cmd = "\(dir)\(sh(ClaudeAgent.findClaude() ?? "claude")) /login"
                    let lit = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                    let script = "tell application \"Terminal\" to do script \"\(lit)\"\ntell application \"Terminal\" to activate"
                    NSAppleScript(source: script)?.executeAndReturnError(nil)
                }
                LabeledContent("CLI") {
                    Text(ClaudeAgent.findClaude() ?? "not found").font(.system(.caption, design: .monospaced))
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .padding(.vertical, 8)
        .onChange(of: workDir) { agent.loadSessions() }
        .onChange(of: configDir) { agent.loadSessions() }
    }
}

import AppKit
import SwiftUI

struct LayoutView: View {
    @Environment(InspectorStore.self) private var store
    @AppStorage("layoutShowApp") private var showApp = true
    @AppStorage("layoutShowInternal") private var showInternal = false
    @State private var search = ""
    @State private var hovered: Int?

    private func isShown(_ n: LayoutNode) -> Bool {
        if n.kind == .app && !showApp { return false }
        if n.isInternal && !showInternal { return false }
        return true
    }

    private var visibleNodes: [LayoutNode] {
        (store.layout?.flat ?? []).filter(isShown)
    }

    private var matches: Set<Int> {
        guard !search.isEmpty else { return [] }
        return Set(visibleNodes.filter {
            $0.name.localizedCaseInsensitiveContains(search) || ($0.text?.localizedCaseInsensitiveContains(search) ?? false)
                || $0.path.localizedCaseInsensitiveContains(search)
        }.map(\.id))
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if store.inspectMode { InspectBanner().transition(.move(edge: .top).combined(with: .opacity)) }
            if let snap = store.layout {
                HSplitView {
                    DeviceCanvas(snapshot: snap, nodes: visibleNodes, matches: matches, hovered: $hovered)
                        .frame(minWidth: 300, idealWidth: 430, maxWidth: 700)
                    VSplitView {
                        ComponentTree(nodes: visibleNodes, matches: matches, hovered: $hovered)
                            .frame(minHeight: 160, idealHeight: 280)
                        Group {
                            if let n = snap.node(store.selectedLayoutID) {
                                ComponentDetail(node: n).id(n.id)
                            } else {
                                EmptyState(icon: "cursorarrow.click.2", title: "Pick a component",
                                           subtitle: "Click a box on the device or a row in the tree to see its props, catalog entry and source.")
                            }
                        }
                        .frame(minHeight: 220, maxHeight: .infinity)
                    }
                    .frame(minWidth: 420)
                }
            } else if let err = store.layoutError {
                EmptyState(icon: "exclamationmark.triangle", title: "Couldn't capture the layout", subtitle: err)
            } else {
                EmptyState(icon: "square.on.square.dashed", title: "Capturing layout…",
                           subtitle: "Reads the component tree and on-screen frames of the current screen.")
            }
        }
        .task {
            if store.layout == nil { await store.captureLayout() }
        }
    }

    private var toolbar: some View {
        @Bindable var store = store
        let flat = store.layout?.flat ?? []
        let v2 = flat.filter { $0.kind == .lib && $0.isPublic && $0.gen == "v2" }.count
        let v1 = flat.filter { $0.kind == .lib && $0.isPublic && $0.gen == "v1" }.count
        let app = flat.filter { $0.kind == .app }.count
        let internalCount = flat.filter(\.isInternal).count
        return HStack(spacing: 8) {
            Button {
                Task { await store.captureLayout() }
            } label: {
                Label("Capture", systemImage: "camera.viewfinder")
                    .symbolEffect(.bounce, value: store.layout?.takenAt)
            }
            .keyboardShortcut("r", modifiers: .command)
            .help("Capture the current screen (⌘R)")
            Toggle(isOn: $store.layoutLive) { Label("Live", systemImage: "dot.radiowaves.left.and.right") }
                .toggleStyle(.button)
                .help("Re-capture every 2 seconds")
            Toggle(isOn: Binding(get: { store.inspectMode }, set: { on in
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { store.inspectMode = on }
                Task { await store.setInspectMode(on) }
            })) {
                Label("Inspect", systemImage: store.inspectMode ? "hand.tap.fill" : "hand.tap")
                    .symbolEffect(.bounce, value: store.pickCount)
            }
            .toggleStyle(.button)
            .tint(Theme.purple)
            .keyboardShortcut("i", modifiers: .command)
            .disabled(store.state != .connected)
            .help("Element inspect mode (⌘I): tap an element in the app to select it here. Taps don't reach the app while it's on.")
            if store.layoutLoading { ProgressView().controlSize(.small) }
            SearchField(text: $search, prompt: "Find component, text or file")
            Spacer(minLength: 8)
            LegendToggle(color: Theme.green, label: "v2", count: v2, on: .constant(true))
            LegendToggle(color: Theme.yellow, label: "v1", count: v1, on: .constant(true))
            LegendToggle(color: Theme.blue, label: "App", count: app, on: $showApp)
            LegendToggle(color: Theme.text3, label: "Internal", count: internalCount, on: $showInternal)
            if let snap = store.layout {
                CopyButton(title: "Copy layout") { snap.outline(includeApp: showApp, includeInternal: showInternal) }
                AskLayoutButton(snapshot: snap, includeApp: showApp, includeInternal: showInternal)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct LegendToggle: View {
    let color: Color
    let label: String
    let count: Int
    @Binding var on: Bool

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { on.toggle() }
        } label: {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2).stroke(color, lineWidth: 1.5)
                    .background(RoundedRectangle(cornerRadius: 2).fill(color.opacity(on ? 0.25 : 0)))
                    .frame(width: 10, height: 10)
                Text(label)
                Text("\(count)").monospacedDigit().foregroundStyle(Theme.text3)
                    .contentTransition(.numericText(value: Double(count)))
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(on ? Theme.text1 : Theme.text3)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(on ? 0.06 : 0.02)))
            .overlay(Capsule().stroke(Theme.stroke))
        }
        .buttonStyle(.plain)
    }
}

struct AskLayoutButton: View {
    @Environment(ClaudeAgent.self) private var agent
    @AppStorage("showClaude") private var showClaude = true
    let snapshot: LayoutSnapshot
    let includeApp: Bool
    let includeInternal: Bool

    var body: some View {
        PillButton(title: "Ask Claude", icon: "sparkles", prominent: true) {
            agent.attach("Layout: \(snapshot.screen ?? "screen")", icon: "square.on.square.dashed",
                         content: "Component layout of the current screen (V2/V1 = component library generation, APP = app component with source file):\n\n"
                            + snapshot.outline(includeApp: includeApp, includeInternal: includeInternal))
            withAnimation(.spring(response: 0.4)) { showClaude = true }
        }
    }
}

// MARK: - Device canvas

struct DeviceCanvas: View {
    @Environment(InspectorStore.self) private var store
    let snapshot: LayoutSnapshot
    let nodes: [LayoutNode]
    let matches: Set<Int>
    @Binding var hovered: Int?

    var body: some View {
        let ordered = nodes.sorted { $0.rect.width * $0.rect.height > $1.rect.width * $1.rect.height }
        VStack(spacing: 8) {
            GeometryReader { geo in
                let win = snapshot.window
                let scale = max(0.1, min((geo.size.width - 36) / win.width, (geo.size.height - 24) / win.height))
                let size = CGSize(width: win.width * scale, height: win.height * scale)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 34 * scale, style: .continuous)
                        .fill(Color.black.opacity(0.55))
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { index, node in
                        BoxView(node: node, scale: scale, window: win, index: index,
                                selected: store.selectedLayoutID == node.id,
                                hovered: hovered == node.id,
                                dimmed: !matches.isEmpty && !matches.contains(node.id),
                                onHover: { inside in
                                    if inside { hovered = node.id } else if hovered == node.id { hovered = nil }
                                },
                                onTap: {
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { store.selectedLayoutID = node.id }
                                })
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 34 * scale, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 34 * scale, style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 2))
                .shadow(color: Theme.red.opacity(0.15), radius: 30)
                .id(snapshot.takenAt) // replay the entrance animation per capture
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            HoverFooter(node: snapshot.node(hovered) ?? snapshot.node(store.selectedLayoutID), snapshot: snapshot)
        }
        .padding(12)
    }
}

struct BoxView: View {
    let node: LayoutNode
    let scale: CGFloat
    let window: CGSize
    let index: Int
    let selected: Bool
    let hovered: Bool
    let dimmed: Bool
    let onHover: (Bool) -> Void
    let onTap: () -> Void
    @State private var shown = false

    var body: some View {
        let r = node.rect
        let w = max(1, r.width * scale), h = max(1, r.height * scale)
        let active = selected || hovered
        ZStack(alignment: .topLeading) {
            Rectangle().fill(node.color.opacity(active ? 0.22 : (node.kind == .app ? 0.015 : 0.05)))
            if selected {
                MarchingAnts(color: node.color)
            } else {
                Rectangle().stroke(node.color.opacity(active ? 1 : (node.kind == .app ? 0.35 : 0.6)), lineWidth: active ? 1.5 : 0.7)
            }
            if w > 46 && h > 13 && (node.kind == .lib || active) {
                Text(node.name)
                    .font(.system(size: max(7.5, min(10, h * 0.45)), weight: .semibold, design: .rounded))
                    .foregroundStyle(node.color.opacity(active ? 1 : 0.85))
                    .lineLimit(1)
                    .padding(.horizontal, 2)
                    .offset(y: 1)
            }
            if node.name == "Text", let t = node.text, h > 9 {
                Text(t)
                    .font(.system(size: max(6, min(h * 0.55, 11))))
                    .foregroundStyle(Theme.text1.opacity(0.75))
                    .lineLimit(2)
                    .minimumScaleFactor(0.5)
                    .frame(width: w, height: h, alignment: .center)
            }
        }
        .frame(width: w, height: h)
        .contentShape(Rectangle())
        .opacity(dimmed ? 0.15 : 1)
        .scaleEffect(shown ? 1 : 0.6)
        .opacity(shown ? 1 : 0)
        .offset(x: r.minX * scale, y: r.minY * scale)
        .onHover(perform: onHover)
        .onTapGesture(perform: onTap)
        .help("\(node.badge) \(node.name) · \(node.sizeLabel)")
        .onAppear {
            // Stagger outward from the screen centre (anime.js stagger({ from: 'center' })).
            let dx = r.midX - window.width / 2, dy = r.midY - window.height / 2
            let delay = min(0.7, Double(hypot(dx, dy)) / Double(max(window.height, 1)) * 0.9)
            withAnimation(.spring(response: 0.5, dampingFraction: 0.68).delay(delay)) { shown = true }
        }
    }
}

/// Animated dashed outline for the selected box.
struct MarchingAnts: View {
    let color: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let phase = CGFloat(ctx.date.timeIntervalSinceReferenceDate * 24).truncatingRemainder(dividingBy: 12)
            Rectangle()
                .stroke(color, style: StrokeStyle(lineWidth: 2, dash: [6, 6], dashPhase: -phase))
                .shadow(color: color.opacity(0.8), radius: 6)
        }
    }
}

struct HoverFooter: View {
    let node: LayoutNode?
    let snapshot: LayoutSnapshot

    var body: some View {
        HStack(spacing: 8) {
            if let n = node {
                KindBadge(node: n)
                Text(n.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text1)
                Text("\(Int(n.rect.minX)),\(Int(n.rect.minY)) · \(n.sizeLabel)")
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text3)
                Spacer()
            } else {
                Text("\(snapshot.screen ?? "Screen") · \(snapshot.flat.count) components · \(snapshot.ms)ms")
                    .font(.system(size: 11)).foregroundStyle(Theme.text3)
                if snapshot.truncated { Text("(truncated)").font(.system(size: 11)).foregroundStyle(Theme.orange) }
                Spacer()
                Text(Fmt.shortTime.string(from: snapshot.takenAt)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text3)
            }
        }
        .lineLimit(1)
        .frame(height: 20)
        .animation(.easeOut(duration: 0.12), value: node?.id)
    }
}

struct KindBadge: View {
    let node: LayoutNode

    var body: some View {
        Text(node.badge)
            .font(.system(size: 9, weight: .heavy, design: .rounded))
            .foregroundStyle(node.color)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(node.color.opacity(0.14)))
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: - Tree

struct ComponentTree: View {
    @Environment(InspectorStore.self) private var store
    let nodes: [LayoutNode]
    let matches: Set<Int>
    @Binding var hovered: Int?

    var body: some View {
        @Bindable var store = store
        let minDepth = nodes.map(\.depth).min() ?? 0
        ScrollViewReader { proxy in
            List(nodes, selection: $store.selectedLayoutID) { n in
                HStack(spacing: 6) {
                    Spacer().frame(width: CGFloat(min(n.depth - minDepth, 18)) * 12)
                    KindBadge(node: n)
                    Text(n.name)
                        .font(.system(size: 12, weight: n.kind == .lib ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(matches.contains(n.id) ? Theme.orange : (n.kind == .app ? Theme.text2 : Theme.text1))
                    if let t = n.text {
                        Text("\"\(t)\"").font(.system(size: 11)).foregroundStyle(Theme.text3).truncationMode(.tail)
                    }
                    Spacer(minLength: 4)
                    Text(n.sizeLabel).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.text3)
                }
                .lineLimit(1)
                .tag(n.id)
                .listRowBackground(hovered == n.id ? n.color.opacity(0.1) : Color.clear)
                .onHover { inside in
                    if inside { hovered = n.id } else if hovered == n.id { hovered = nil }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 22)
            .onChange(of: store.selectedLayoutID) {
                if let id = store.selectedLayoutID { withAnimation { proxy.scrollTo(id, anchor: .center) } }
            }
        }
    }
}

// MARK: - Detail

struct ComponentDetail: View {
    @Environment(InspectorStore.self) private var store
    @Environment(ClaudeAgent.self) private var agent
    @AppStorage("showClaude") private var showClaude = true
    let node: LayoutNode
    @State private var detail: LayoutDetail?

    private var entry: ComponentCatalog.Entry? {
        node.kind == .lib && node.isPublic ? store.catalog?.entry(gen: node.gen, name: node.name) : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header.staggerIn(0)
                actions.staggerIn(1)
                StyleTokensCard(node: node, detail: detail, tokens: store.tokens).staggerIn(2)
                if let m = entry?.migration { MigrationCard(migration: m).staggerIn(2) }
                if let e = entry {
                    PropsTable(entry: e, live: node.props).staggerIn(3)
                } else if node.kind == .lib && node.isPublic {
                    if store.catalog == nil {
                        HStack(spacing: 8) {
                            Text("No component mapping loaded.")
                                .font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                            Button("Load JSON…") { store.loadCatalogJSON() }
                                .controlSize(.small)
                        }
                        if let msg = store.catalogMessage {
                            Text(msg).font(.system(size: 11)).foregroundStyle(.red)
                        }
                    } else {
                        Text("\(node.name) isn't in the catalog for \(node.gen ?? "?").")
                            .font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "Live props") {
                        CopyButton(title: "Copy JSON") { detail?.propsJSON ?? node.propsJSON }
                    }
                    CodeTextView(text: detail?.propsJSON ?? node.propsJSON)
                        .frame(minHeight: 160, idealHeight: 260)
                        .glassCard(cornerRadius: 10)
                }
                .staggerIn(4)
            }
            .padding(16)
        }
        .task { detail = await store.layoutDetail(for: node) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                KindBadge(node: node)
                Text(node.name).font(.system(size: 20, weight: .heavy, design: .rounded)).foregroundStyle(Theme.text1)
                Spacer()
                Text("\(Int(node.rect.minX)),\(Int(node.rect.minY)) · \(node.sizeLabel)")
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text3)
            }
            if let e = entry {
                Text("import { \(node.name.split(separator: ".").first ?? "") } from '\(e.import)'")
                    .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.purple)
                    .textSelection(.enabled)
            }
            Text(node.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text3)
                .textSelection(.enabled).lineLimit(2).truncationMode(.head)
            if let d = detail {
                if !d.owners.isEmpty {
                    Text("Rendered by " + d.owners.prefix(4).joined(separator: " ← "))
                        .font(.system(size: 11)).foregroundStyle(Theme.text2).lineLimit(2)
                }
                if let src = d.source {
                    Button { store.openInEditor(src) } label: {
                        Label("\(src.displayPath):\(src.line)", systemImage: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 11, design: .monospaced))
                    }
                    .buttonStyle(.link)
                    .help("Open the JSX that created this element in your editor")
                }
            }
            if let t = node.text {
                Text("“\(t)”").font(.system(size: 12)).foregroundStyle(Theme.text2).lineLimit(3)
            }
        }
    }

    private var actions: some View {
        FlowLayout(spacing: 6) {
            if let e = entry, let url = store.catalog?.docsURL(e) {
                PillButton(title: "Docs", icon: "book") { NSWorkspace.shared.open(url) }
                    .help(e.docsVerified == true ? url.absoluteString : "\(url.absoluteString)\n(link guessed from module folder; fix docsPath in the catalog if wrong)")
            }
            if let src = detail?.source {
                PillButton(title: "Open source", icon: "chevron.left.forwardslash.chevron.right") { store.openInEditor(src) }
            }
            CopyButton(title: "Copy info", icon: "text.document") { markdown }
            CopyButton(title: "Copy name", icon: "textformat") { node.name }
            PillButton(title: "Ask Claude", icon: "sparkles", prominent: true) {
                agent.attach("\(node.badge) \(node.name)", icon: "square.on.square.dashed", content: markdown)
                withAnimation(.spring(response: 0.4)) { showClaude = true }
            }
        }
    }

    private var markdown: String {
        var s = "### \(node.name) (\(node.badge))\n- Source: `\(node.path)`\n- Frame: x \(Int(node.rect.minX)), y \(Int(node.rect.minY)), \(node.sizeLabel)\n"
        if let e = entry { s += "- Import: `import { \(node.name) } from '\(e.import)'`\n" }
        if let d = detail {
            if !d.owners.isEmpty { s += "- Rendered by: \(d.owners.joined(separator: " ← "))\n" }
            if let src = d.source { s += "- JSX location: \(src.displayPath):\(src.line)\n" }
        }
        if let m = entry?.migration { s += "- v1 → v2: \((m.v2 ?? []).joined(separator: ", ")) (\(m.confidence ?? "?")) \(m.note ?? "")\n" }
        if let t = node.text { s += "- Text: \"\(t)\"\n" }
        if let d = detail, let t = store.tokens {
            s += StyleTokensCard.markdown(node: node, detail: d, tokens: t)
        }
        s += "\n**Props**\n```json\n\(detail?.propsJSON ?? node.propsJSON)\n```\n"
        return s
    }
}

struct MigrationCard: View {
    let migration: ComponentCatalog.Migration

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Theme.yellow)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("v1 component").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.yellow)
                    if let v2 = migration.v2, !v2.isEmpty {
                        Text("→ v2 \(v2.joined(separator: " / "))").font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.green)
                    } else {
                        Text("no v2 equivalent").font(.system(size: 12)).foregroundStyle(Theme.text3)
                    }
                    if let c = migration.confidence { Chip(icon: "checkmark.seal", text: c, color: Theme.text2) }
                }
                if let note = migration.note {
                    Text(note).font(.system(size: 11.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.yellow.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.yellow.opacity(0.3)))
    }
}

/// Catalog props vs. what's actually passed right now.
struct PropsTable: View {
    let entry: ComponentCatalog.Entry
    let live: [String: Any]

    var body: some View {
        let documented = Set(entry.props.map(\.name))
        let extra = live.keys.filter { !documented.contains($0) && $0 != "children" }.sorted()
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: entry.propsType ?? "Props", count: entry.props.count) {
                if let ext = entry.extends, !ext.isEmpty {
                    Text("extends \(ext.joined(separator: ", "))").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.text3)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(entry.props.enumerated()), id: \.element.name) { i, p in
                    PropRow(prop: p, value: live[p.name], isSet: live[p.name] != nil)
                        .staggerIn(i, step: 0.015)
                }
            }
            if !extra.isEmpty {
                Text("Passed but not in \(entry.propsType ?? "props")\(entry.extends?.isEmpty == false ? " (may be inherited)" : ""): " + extra.joined(separator: ", "))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.orange.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .glassCard()
    }
}

struct PropRow: View {
    let prop: ComponentCatalog.Prop
    let value: Any?
    let isSet: Bool

    private var valueText: String {
        guard let value else { return "" }
        if let s = value as? String { return s.hasPrefix("[") || s.hasPrefix("<") ? s : "\"\(s)\"" }
        if let n = value as? NSNumber { return "\(n)" }
        if JSONSerialization.isValidJSONObject(value), let d = try? JSONSerialization.data(withJSONObject: value) {
            return String(decoding: d, as: UTF8.self)
        }
        return "\(value)"
    }

    var body: some View {
        let missingRequired = !prop.optional && !isSet
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle()
                .fill(missingRequired ? Theme.red : (isSet ? Theme.green : Color.clear))
                .overlay(Circle().stroke(isSet ? Color.clear : Theme.text3, lineWidth: 1))
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(prop.name + (prop.optional ? "?" : ""))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(prop.deprecated == true ? Theme.text3 : Theme.blue)
                        .strikethrough(prop.deprecated == true)
                    Text(prop.type).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.text3).lineLimit(1)
                    if prop.deprecated == true { Chip(icon: "exclamationmark.triangle", text: "deprecated", color: Theme.orange) }
                    if missingRequired { Chip(icon: "exclamationmark.circle", text: "required", color: Theme.red) }
                }
                if let doc = prop.doc {
                    Text(doc).font(.system(size: 10.5)).foregroundStyle(Theme.text3).lineLimit(2)
                }
            }
            Spacer(minLength: 6)
            if isSet {
                Text(valueText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.green)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 180, alignment: .trailing)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(isSet ? Theme.green.opacity(0.04) : Color.clear))
    }
}

// MARK: - Inspect mode

struct InspectBanner: View {
    @Environment(InspectorStore.self) private var store

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.tap.fill")
                .foregroundStyle(Theme.purple)
                .symbolEffect(.pulse, options: .repeating)
            Text("Inspect mode: tap any element in the app to select it.")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text1)
            Text("Taps are captured, so buttons won't fire.")
                .font(.system(size: 11)).foregroundStyle(Theme.text3)
            Spacer()
            Button("Done") {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { store.inspectMode = false }
                Task { await store.setInspectMode(false) }
            }
            .buttonStyle(.link)
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Theme.purple.opacity(0.12))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.purple.opacity(0.35)).frame(height: 1) }
    }
}

// MARK: - Style → design tokens

struct StyleTokensCard: View {
    let node: LayoutNode
    let detail: LayoutDetail?
    let tokens: DesignTokens?
    @State private var showRaw = false

    private struct Group: Identifiable {
        let id: String
        let title: String
        let rows: [TokenMatch]
    }

    private var groups: [Group] {
        guard let d = detail, let t = tokens else { return [] }
        return Self.groups(node: node, detail: d, tokens: t).map { Group(id: $0.title, title: $0.title, rows: $0.rows) }
    }

    static func groups(node: LayoutNode, detail d: LayoutDetail, tokens t: DesignTokens) -> [(title: String, rows: [TokenMatch])] {
        var out: [(String, [TokenMatch])] = []
        out.append(("Frame", StyleTokenMapper.frame(node.rect, tokens: t)))
        if let v = d.viewStyle, !v.style.isEmpty { out.append(("View · \(v.type)", StyleTokenMapper.map(style: v.style, tokens: t))) }
        if let x = d.textStyle, !x.style.isEmpty { out.append(("Text · \(x.type)", StyleTokenMapper.map(style: x.style, tokens: t))) }
        return out.filter { !$0.1.isEmpty }
    }

    static func markdown(node: LayoutNode, detail: LayoutDetail, tokens: DesignTokens) -> String {
        var s = "\n**Style → tokens**\(tokens.mode.map { " (theme: \($0))" } ?? "")\n"
        for g in groups(node: node, detail: detail, tokens: tokens) {
            s += "- \(g.title)\n"
            for r in g.rows where r.status != .raw {
                switch r.status {
                case .token: s += "  - `\(r.prop): \(r.value)` → `\(r.tokens.joined(separator: "` / `"))`\n"
                case .off: s += "  - `\(r.prop): \(r.value)` ⚠︎ off-token\(r.nearest.map { ", nearest `\($0)`" } ?? "")\n"
                case .raw: break
                }
            }
        }
        return s
    }

    var body: some View {
        let gs = groups
        let all = gs.flatMap(\.rows)
        let onToken = all.filter { $0.status == .token }.count
        let off = all.filter { $0.status == .off }.count
        let raw = all.filter { $0.status == .raw }.count
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Style → tokens") {
                if let mode = tokens?.mode { Chip(icon: mode == "dark" ? "moon.fill" : "sun.max.fill", text: mode, color: Theme.text2) }
                if onToken > 0 { Chip(icon: "checkmark.seal.fill", text: "\(onToken) token", color: Theme.green) }
                if off > 0 { Chip(icon: "exclamationmark.triangle.fill", text: "\(off) off-token", color: Theme.orange) }
                if raw > 0 {
                    Button { withAnimation(.easeOut(duration: 0.2)) { showRaw.toggle() } } label: {
                        Chip(icon: showRaw ? "eye.slash" : "eye", text: "\(raw) other", color: Theme.text3)
                    }
                    .buttonStyle(.plain)
                    .help(showRaw ? "Hide style props with no token category" : "Show style props with no token category")
                }
            }
            if detail == nil {
                ProgressView().controlSize(.small)
            } else if tokens == nil {
                Text("No design tokens found in the app. Needs a dev build that has loaded the component library (v2 for spacing/radius/size/typography).")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
            } else if gs.isEmpty {
                Text("No style on this component.").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
            } else {
                ForEach(gs) { g in
                    let rows = g.rows.filter { showRaw || $0.status != .raw }
                    if !rows.isEmpty {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(g.title).font(.system(size: 10.5, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text3)
                                .padding(.bottom, 3)
                            ForEach(rows) { TokenRow(match: $0) }
                        }
                    }
                }
            }
        }
        .padding(12)
        .glassCard()
    }
}

struct TokenRow: View {
    let match: TokenMatch

    private var tint: Color {
        switch match.status {
        case .token: Theme.green
        case .off: Theme.orange
        case .raw: Theme.text3
        }
    }

    private var copyText: String { match.tokens.first ?? match.value }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: match.status == .token ? "checkmark.circle.fill" : match.status == .off ? "exclamationmark.triangle.fill" : "circle")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 10)
            Text(match.prop)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.blue)
                .frame(minWidth: 110, alignment: .leading)
            if let sw = match.swatch {
                RoundedRectangle(cornerRadius: 3).fill(sw)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.25)))
                    .frame(width: 12, height: 12)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
            }
            Text(match.value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 1) {
                ForEach(match.tokens, id: \.self) { t in
                    Text(t).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(Theme.green)
                }
                if match.status == .off {
                    Text(match.nearest.map { "≈ \($0)" } ?? "no token")
                        .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.orange)
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(tint.opacity(match.status == .raw ? 0 : 0.05)))
        .contentShape(Rectangle())
        .contextMenu {
            Button("Copy \(copyText)") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(copyText, forType: .string)
            }
        }
        .help(match.status == .off ? "Value isn't a design token" : match.tokens.joined(separator: "\n"))
    }
}

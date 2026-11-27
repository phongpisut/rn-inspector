import SwiftUI

struct NetworkView: View {
    @Environment(InspectorStore.self) private var store
    @State private var search = ""
    @State private var onlyErrors = false
    @State private var method: String?

    private var filtered: [NetworkRequest] {
        store.requests.filter { r in
            (!onlyErrors || r.isError)
                && (method == nil || r.method == method)
                && (search.isEmpty || r.url.localizedCaseInsensitiveContains(search)
                    || (r.screenName?.localizedCaseInsensitiveContains(search) ?? false)
                    || "\(r.status ?? 0)".hasPrefix(search))
        }
    }

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            filterBar
            HSplitView {
                requestList(selection: $store.selectedRequestID)
                    .frame(minWidth: 340, idealWidth: 470, maxWidth: 720)
                Group {
                    if let r = store.request(store.selectedRequestID) {
                        RequestDetail(req: r).id(r.id)
                    } else {
                        EmptyState(icon: "arrow.up.arrow.down", title: "Pick a request",
                                   subtitle: "Select any call to see headers, bodies and timing, and copy them in the format you need.")
                    }
                }
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var filterBar: some View {
        let methods = Array(Set(store.requests.map(\.method))).sorted()
        return HStack(spacing: 8) {
            SearchField(text: $search, prompt: "Filter by URL, screen or status")
            Picker("", selection: $method) {
                Text("All methods").tag(String?.none)
                ForEach(methods, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            .labelsHidden()
            .fixedSize()
            Toggle(isOn: $onlyErrors.animation(.spring(response: 0.35))) {
                Label("Errors only", systemImage: "exclamationmark.triangle")
            }
            .toggleStyle(.button)
            .tint(Theme.red)
            Spacer()
            Text("\(filtered.count) of \(store.requests.count)")
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.text3)
                .contentTransition(.numericText())
            CopyButton(title: "Copy list") {
                filtered.map { "\($0.method) \($0.statusLabel) \(Fmt.ms($0.durationMs)) \($0.url)" }.joined(separator: "\n")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func requestList(selection: Binding<String?>) -> some View {
        let maxMs = max(filtered.compactMap(\.durationMs).max() ?? 1, 1)
        return ScrollViewReader { proxy in
            List(filtered, selection: selection) { req in
                RequestRow(req: req, maxMs: maxMs)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .contextMenu {
                        Button("Copy URL") { copyToPasteboard(req.url) }
                        Button("Copy as cURL") { copyToPasteboard(Export.curl(req)) }
                        Button("Copy response body") { copyToPasteboard(Fmt.pretty(req.responseBody)) }
                        Button("Copy as Markdown") { copyToPasteboard(Export.markdown(req)) }
                    }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onChange(of: store.requests.count) {
                guard store.selectedRequestID == nil, let last = filtered.last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
        .overlay {
            if store.requests.isEmpty {
                EmptyState(icon: "antenna.radiowaves.left.and.right", title: "No traffic yet",
                           subtitle: "fetch / XHR calls from the app show up here live, with timings and bodies.")
            }
        }
    }
}

struct RequestRow: View {
    let req: NetworkRequest
    let maxMs: Double

    var body: some View {
        HStack(spacing: 10) {
            MethodBadge(method: req.method)
            VStack(alignment: .leading, spacing: 2) {
                Text(req.path)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(req.isError ? Color(hex: 0xFFB4BC) : Theme.text1)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    Text(req.host)
                    if let s = req.screenName {
                        Text("·")
                        Text(req.attribution == .exact ? s : "≈ \(s)")
                            .foregroundStyle(Theme.orange.opacity(req.attribution == .exact ? 0.85 : 0.5))
                    }
                    if let f = req.appFrame {
                        Text("·")
                        Text("\(f.method) (\(f.fileName))").foregroundStyle(Theme.purple.opacity(0.85))
                    }
                    Text("·")
                    Text(Fmt.time.string(from: req.startDate))
                }
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.text3)
                .lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 4) {
                    if req.phase == .pending {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text(req.status.map(String.init) ?? "ERR")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.status(req))
                    }
                    Text(Fmt.ms(req.durationMs))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.duration(req.durationMs))
                        .contentTransition(.numericText(value: req.durationMs ?? 0))
                }
                DurationBar(ms: req.durationMs, maxMs: maxMs)
                    .frame(width: 80)
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .staggerIn(enabled: req.isFresh)
        .animation(.spring(response: 0.5, dampingFraction: 0.75), value: req.durationMs)
    }
}

struct DurationBar: View {
    let ms: Double?
    let maxMs: Double

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.06))
                Capsule()
                    .fill(Theme.duration(ms).gradient)
                    .frame(width: ms == nil ? 0 : max(3, g.size.width * CGFloat(min(1, (ms ?? 0) / maxMs))))
            }
        }
        .frame(height: 3)
    }
}

// MARK: - Detail

struct RequestDetail: View {
    enum Pane: String, CaseIterable, Identifiable {
        case overview = "Overview", request = "Request", response = "Response"
        var id: String { rawValue }
    }

    @Environment(ClaudeAgent.self) private var agent
    @AppStorage("showClaude") private var showClaude = true
    let req: NetworkRequest
    @State private var pane: Pane = .response
    @Namespace private var ns

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header.staggerIn(0)
            copyBar.staggerIn(1)
            paneBar.staggerIn(2)
            Group {
                switch pane {
                case .overview: OverviewPane(req: req)
                case .request: RequestPane(req: req)
                case .response: ResponsePane(req: req)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .staggerIn(3)
        }
        .padding(18)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                MethodBadge(method: req.method)
                Text(req.statusLabel)
                    .lineLimit(1)
                    .fixedSize()
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.status(req))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.status(req).opacity(0.12)))
                Chip(icon: "timer", text: Fmt.ms(req.durationMs), color: Theme.duration(req.durationMs))
                if let s = req.screenName { ScreenTag(name: s, estimated: req.attribution == .estimated) }
                Spacer()
                Text(Fmt.time.string(from: req.startDate)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text3)
                    .lineLimit(1)
                    .fixedSize()
            }
            Text(req.url)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.text1)
                .textSelection(.enabled)
                .lineLimit(5)
                .fixedSize(horizontal: false, vertical: true)
            if let e = req.error {
                Label(e, systemImage: "xmark.octagon.fill").font(.system(size: 12)).foregroundStyle(Theme.red)
            }
        }
    }

    private var copyBar: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            CopyButton(title: "URL", icon: "link") { req.url }
            CopyButton(title: "cURL", icon: "terminal") { Export.curl(req) }
            CopyButton(title: "Request", icon: "arrow.up.doc") { Export.requestText(req) }
            CopyButton(title: "Response", icon: "arrow.down.doc") { Fmt.pretty(req.responseBody) }
            CopyButton(title: "Markdown", icon: "text.document") { Export.markdown(req) }
            CopyButton(title: "JSON", icon: "curlybraces") { Export.json(req) }
            PillButton(title: "Ask Claude", icon: "sparkles", prominent: true) {
                agent.attach("\(req.method) \(req.path)", icon: "arrow.up.arrow.down", content: Export.markdown(req, bodyLimit: 12_000))
                withAnimation(.spring(response: 0.4)) { showClaude = true }
            }
        }
    }

    private var paneBar: some View {
        HStack(spacing: 18) {
            ForEach(Pane.allCases) { p in
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { pane = p }
                } label: {
                    VStack(spacing: 6) {
                        Text(p.rawValue)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(pane == p ? Theme.text1 : Theme.text3)
                        ZStack {
                            Capsule().fill(Color.clear).frame(height: 2)
                            if pane == p {
                                Capsule().fill(Theme.accent).frame(height: 2).matchedGeometryEffect(id: "underline", in: ns)
                            }
                        }
                    }
                    .fixedSize()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.stroke).frame(height: 1) }
    }
}

struct OverviewPane: View {
    let req: NetworkRequest

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Timing") { EmptyView() }
                    TimingBar(ttfb: req.ttfbMs, total: req.durationMs)
                }
                .padding(14)
                .glassCard()

                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "General") { EmptyView() }
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                        row("URL", req.url)
                        row("Method", req.method)
                        row("Status", req.statusLabel)
                        row("Screen", req.screenName.map {
                            req.attribution == .exact ? "\($0)   (tagged when sent)" : "≈ \($0)   (estimated from timing)"
                        } ?? "—")
                        row("Started", Fmt.time.string(from: req.startDate))
                        row("Duration", Fmt.ms(req.durationMs))
                        row("Waiting (TTFB)", Fmt.ms(req.ttfbMs))
                        row("Download", req.durationMs.flatMap { d in req.ttfbMs.map { Fmt.ms(max(0, d - $0)) } } ?? "—")
                        row("Size", Fmt.bytes(req.encodedSize))
                        row("MIME type", req.mimeType ?? "—")
                    }
                }
                .padding(14)
                .glassCard()

                if !req.initiator.isEmpty {
                    InitiatorSection(req: req)
                }

                if !req.queryItems.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Query parameters", count: req.queryItems.count) {
                            CopyButton(title: "Copy") { req.queryItems.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "\n") }
                        }
                        KeyValueList(pairs: req.queryItems.map { ($0.name, $0.value ?? "") })
                    }
                    .padding(14)
                    .glassCard()
                }
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.text3)
            Text(v).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.text1).textSelection(.enabled)
        }
    }
}

/// Two-phase timing bar that draws itself in sequence (anime.js timeline style).
struct TimingBar: View {
    let ttfb: Double?
    let total: Double?
    @State private var phase1 = false
    @State private var phase2 = false

    var body: some View {
        let t = max(total ?? 0, 0.001)
        let waitFrac = CGFloat(min(1, max(0, (ttfb ?? t) / t)))
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    Capsule().fill(Theme.blue.gradient)
                        .frame(width: phase1 ? max(4, g.size.width * waitFrac - 1) : 0)
                    Capsule().fill(Theme.green.gradient)
                        .frame(width: phase2 ? max(4, g.size.width * (1 - waitFrac) - 1) : 0)
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 12)
            HStack(spacing: 16) {
                legend(Theme.blue, "Waiting (TTFB)", Fmt.ms(ttfb))
                legend(Theme.green, "Content download", total.flatMap { d in ttfb.map { Fmt.ms(max(0, d - $0)) } } ?? "—")
                Spacer()
                Text(Fmt.ms(total))
                    .font(.system(size: 20, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.duration(total))
                    .contentTransition(.numericText(value: total ?? 0))
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.75).delay(0.15)) { phase1 = true }
            withAnimation(.spring(response: 0.6, dampingFraction: 0.75).delay(0.45)) { phase2 = true }
        }
    }

    private func legend(_ c: Color, _ label: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(label).font(.system(size: 11)).foregroundStyle(Theme.text2)
            Text(value).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text1)
        }
    }
}

struct RequestPane: View {
    let req: NetworkRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HeadersSection(title: "Request headers", headers: req.requestHeaders)
            BodySection(title: "Request body", content: req.requestBody, note: req.method == "GET" ? "GET request: no body" : "No body")
        }
    }
}

struct ResponsePane: View {
    let req: NetworkRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HeadersSection(title: "Response headers", headers: req.responseHeaders)
            BodySection(title: "Response body", content: req.responseBody,
                        note: req.responseBodyNote ?? (req.phase == .pending ? "Waiting for response…" : "Empty body"))
        }
    }
}

struct HeadersSection: View {
    let title: String
    let headers: [String: String]
    @State private var expanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: title, count: headers.count) {
                if !headers.isEmpty { CopyButton(title: "Copy headers") { Export.headersText(headers) } }
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { expanded.toggle() }
                } label: {
                    Image(systemName: "chevron.down").rotationEffect(.degrees(expanded ? 0 : -90)).foregroundStyle(Theme.text3)
                }
                .buttonStyle(.plain)
            }
            if expanded && !headers.isEmpty {
                ScrollView {
                    KeyValueList(pairs: headers.sorted { $0.key.lowercased() < $1.key.lowercased() }.map { ($0.key, $0.value) })
                }
                .frame(maxHeight: 180)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(12)
        .glassCard()
    }
}

struct KeyValueList: View {
    let pairs: [(String, String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                KeyValueRow(key: pair.0, value: pair.1)
            }
        }
    }
}

struct KeyValueRow: View {
    let key: String
    let value: String
    @State private var hover = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(key)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.blue)
                .frame(width: 170, alignment: .leading)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(value)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.text1)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton(title: "Copy", icon: "doc.on.doc") { value }
                .opacity(hover ? 1 : 0)
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(hover ? 0.04 : 0)))
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

struct BodySection: View {
    let title: String
    let content: String?
    let note: String

    var body_: String { Fmt.pretty(content) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: title) {
                if let b = content, !b.isEmpty {
                    Text(Fmt.bytes(b.utf8.count)).font(.system(size: 10.5)).foregroundStyle(Theme.text3)
                    CopyButton(title: "Copy pretty") { body_ }
                    CopyButton(title: "Copy raw", icon: "doc.plaintext") { b }
                }
            }
            if let b = content, !b.isEmpty {
                CodeTextView(text: body_)
                    .glassCard(cornerRadius: 10)
            } else {
                Text(note)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text3)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .glassCard(cornerRadius: 10)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Where in the source the request was made (symbolicated JS stack). Click a frame to open it in your editor.
struct InitiatorSection: View {
    @Environment(InspectorStore.self) private var store
    let req: NetworkRequest
    @State private var showLibraries = false

    var body: some View {
        let frames = showLibraries ? req.initiator : req.initiator.filter(\.isApp)
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Called from", count: frames.count) {
                Toggle("Include libraries", isOn: $showLibraries.animation(.spring(response: 0.35)))
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                CopyButton(title: "Copy stack") {
                    req.initiator.map { "\($0.method)  \($0.displayPath):\($0.line):\($0.column)" }.joined(separator: "\n")
                }
            }
            if frames.isEmpty {
                Text("No app frames: the call came from library code only.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.text3)
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(frames.prefix(14).enumerated()), id: \.offset) { i, f in
                    FrameRow(frame: f, primary: f == req.appFrame) { store.openInEditor(f) }
                        .staggerIn(i, step: 0.03)
                }
            }
        }
        .padding(14)
        .glassCard()
    }
}

struct FrameRow: View {
    let frame: StackFrame
    let primary: Bool
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Image(systemName: primary ? "scope" : "arrow.turn.down.right")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(primary ? Theme.orange : Theme.text3)
                    .frame(width: 14)
                Text(frame.method)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(frame.isApp ? Theme.purple : Theme.text3)
                    .lineLimit(1)
                Text("\(frame.displayPath):\(frame.line)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(frame.isApp ? Theme.text2 : Theme.text3)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text3)
                    .opacity(hover ? 1 : 0)
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(primary ? Theme.orange.opacity(0.08) : Color.white.opacity(hover ? 0.05 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .help("Open \(frame.displayPath):\(frame.line) in your editor")
    }
}

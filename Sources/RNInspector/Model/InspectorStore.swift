import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class InspectorStore {
    enum ConnectionState: Equatable {
        case searching
        case connecting
        case connected
        case disconnected(String)
    }

    var targets: [CDPTarget] = []
    var connectedTarget: CDPTarget?
    var state: ConnectionState = .searching
    var logs: [LogEntry] = []
    var requests: [NetworkRequest] = []
    var visits: [ScreenVisit] = []
    var selectedRequestID: String?
    var selectedVisitID: UUID?
    var followLiveScreen = true
    var selectedTab: AppTab = .network
    /// Bumped on each new network request; drives the header ripple.
    var networkPulse = 0

    // Layout tab
    var layout: LayoutSnapshot?
    var layoutError: String?
    var layoutLoading = false
    var selectedLayoutID: Int?
    var layoutLive = false
    var catalog: ComponentCatalog? = ComponentCatalog.load()
    /// Result of the last "Load JSON…" (success summary or error).
    var catalogMessage: String?
    /// Tap-to-select in the running app.
    var inspectMode = false
    /// Design tokens read from the app (reset on connect / reload).
    var tokens: DesignTokens?
    /// Bumps on every in-app pick (drives the canvas pulse).
    var pickCount = 0

    @ObservationIgnored private var requestIndex: [String: NetworkRequest] = [:]
    @ObservationIgnored private var client: CDPClient?
    @ObservationIgnored private var logSeq = 0
    @ObservationIgnored private var reqSeq = 0
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var contextCount = 0
    @ObservationIgnored private var manualDisconnect = false
    @ObservationIgnored private var lastAppId: String?
    @ObservationIgnored private var tickCount = 0
    @ObservationIgnored private var unmatchedBodies: [(entry: [String: Any], received: Date)] = []
    @ObservationIgnored private var pendingTags: [(requestID: String, key: String, t: Date, received: Date)] = []
    private static let frameRegex = try! NSRegularExpression(pattern: #"at (.+?) \((https?://.+):(\d+):(\d+)\)"#)

    private static let maxLogs = 20_000
    private static let ansi = try! NSRegularExpression(pattern: "\u{1B}\\[[0-9;]*[A-Za-z]")

    var port: Int {
        let p = UserDefaults.standard.integer(forKey: "metroPort")
        return p > 0 ? p : 8081
    }

    var autoConnect: Bool { UserDefaults.standard.object(forKey: "autoConnect") as? Bool ?? true }

    init() {
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                let connected = self?.state == .connected
                try? await Task.sleep(for: .milliseconds(connected ? 500 : 1500))
            }
        }
    }

    // MARK: - Lookups & stats

    var currentVisit: ScreenVisit? { visits.last }

    func request(_ id: String?) -> NetworkRequest? { id.flatMap { requestIndex[$0] } }
    func visit(_ id: UUID?) -> ScreenVisit? { id.flatMap { id in visits.first { $0.id == id } } }
    func requests(in visit: ScreenVisit) -> [NetworkRequest] { visit.requestIDs.compactMap { requestIndex[$0] } }

    func logs(in visit: ScreenVisit) -> [LogEntry] {
        let end = visit.end ?? .distantFuture
        return logs.filter { !$0.isMarker && $0.date >= visit.start && $0.date <= end }
    }

    var errorCount: Int {
        logs.reduce(0) { $0 + ($1.level == .error ? 1 : 0) } + requests.reduce(0) { $0 + ($1.isError ? 1 : 0) }
    }

    var averageMs: Double? {
        let d = requests.compactMap(\.durationMs)
        return d.isEmpty ? nil : d.reduce(0, +) / Double(d.count)
    }

    // MARK: - Connection

    private func tick() async {
        if state == .connected {
            tickCount &+= 1
            await drainBodies()
            if tickCount % 3 == 0 {
                await installScreenTracker()
                if inspectMode { await applyInspectMode() }
            }
            if layoutLive, selectedTab == .layout, tickCount % 4 == 0, !layoutLoading { await captureLayout() }
            return
        }
        await refreshTargets()
        guard autoConnect, !manualDisconnect, state != .connecting else { return }
        let preferred = targets.first { $0.appId != nil && $0.appId == lastAppId } ?? targets.first
        if let preferred { connect(preferred) }
    }

    func refreshTargets() async {
        guard let url = URL(string: "http://localhost:\(port)/json/list") else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let list = try JSONDecoder().decode([CDPTarget].self, from: data).filter { $0.webSocketDebuggerUrl != nil }
            if list != targets { targets = list }
            if case .disconnected = state {} else if state != .connected, state != .connecting { state = .searching }
        } catch {
            if !targets.isEmpty { targets = [] }
            if state != .connected, state != .connecting {
                state = .disconnected("Metro not reachable on port \(port)")
            }
        }
    }

    func connect(_ target: CDPTarget) {
        client?.close()
        guard let ws = target.webSocketDebuggerUrl, let url = URL(string: ws) else { return }
        manualDisconnect = false
        lastAppId = target.appId
        connectedTarget = target
        state = .connecting
        contextCount = 0
        tokens = nil

        let c = CDPClient()
        client = c
        c.onEvent = { [weak self] method, params in self?.handle(method, params) }
        c.onClose = { [weak self] reason in
            guard let self, self.client === c else { return }
            self.client = nil
            self.closeVisit()
            self.state = .disconnected(reason ?? "Disconnected")
            self.addMarker("Debugger disconnected")
        }
        c.connect(url: url, origin: "http://localhost:\(port)")

        Task {
            let r = await c.send("Runtime.enable")
            guard self.client === c else { return }
            if let err = r["error"] as? [String: Any] {
                self.state = .disconnected(err["message"] as? String ?? "Connection failed")
                self.client = nil
                return
            }
            await c.send("Log.enable")
            await c.send("Network.enable")
            await c.send("Runtime.addBinding", ["name": ScreenTracker.bindingName])
            await c.send("Runtime.addBinding", ["name": InspectScript.bindingName])
            guard self.client === c else { return }
            self.state = .connected
            self.addMarker("Connected to \(target.title)")
            await self.installScreenTracker()
            if self.inspectMode { await self.applyInspectMode() }
        }
    }

    func disconnect() {
        manualDisconnect = true
        inspectMode = false
        client?.close()
        client = nil
        closeVisit()
        state = .disconnected("Disconnected")
    }

    func clear() {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            logs.removeAll()
            requests.removeAll()
            requestIndex.removeAll()
            selectedRequestID = nil
            if let cur = currentVisit, cur.isLive {
                let fresh = ScreenVisit(name: cur.name, key: cur.key, path: cur.path, start: Date())
                visits = [fresh]
                selectedVisitID = fresh.id
            } else {
                visits.removeAll()
                selectedVisitID = nil
            }
        }
    }

    // MARK: - Event handling

    private func handle(_ method: String, _ p: [String: Any]) {
        switch method {
        case "Runtime.consoleAPICalled": handleConsole(p)
        case "Runtime.exceptionThrown": handleException(p)
        case "Log.entryAdded": handleLogEntry(p)
        case "Runtime.executionContextCreated":
            contextCount += 1
            if contextCount > 1 {
                closeVisit()
                addMarker("App reloaded")
                tokens = nil
                Task {
                    await installScreenTracker()
                    if inspectMode { await applyInspectMode() }
                }
            }
        case "Runtime.bindingCalled" where p["name"] as? String == InspectScript.bindingName:
            Task { await handlePick() }
        case "Runtime.bindingCalled":
            guard p["name"] as? String == ScreenTracker.bindingName,
                  let payload = p["payload"] as? String,
                  let data = payload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            applyScreen(obj)
        case "Network.requestWillBeSent": handleRequest(p)
        case "Network.requestWillBeSentExtraInfo":
            if let r = requestIndex[p["requestId"] as? String ?? ""] {
                r.requestHeaders.merge(Self.stringDict(p["headers"])) { _, new in new }
            }
        case "Network.responseReceived": handleResponse(p)
        case "Network.loadingFinished": handleFinished(p)
        case "Network.loadingFailed": handleFailed(p)
        default: break
        }
    }

    private func handleConsole(_ p: [String: Any]) {
        let args = p["args"] as? [[String: Any]] ?? []
        let type = p["type"] as? String ?? "log"
        let date = Self.num(p["timestamp"]).map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
        let entry = appendLog(level: LogLevel(cdp: type), text: args.map(Self.describe).joined(separator: " "), date: date)
        guard args.contains(where: { $0["objectId"] != nil }), let c = client else { return }
        Task {
            var parts: [String] = []
            for arg in args {
                if let objectId = arg["objectId"] as? String {
                    let r = await c.send("Runtime.callFunctionOn", [
                        "objectId": objectId,
                        "functionDeclaration": ScreenTracker.serializeObject,
                        "returnByValue": true,
                        "silent": true,
                    ])
                    let value = ((r["result"] as? [String: Any])?["result"] as? [String: Any])?["value"] as? String
                    parts.append(value ?? Self.describe(arg))
                } else {
                    parts.append(Self.describe(arg))
                }
            }
            entry.text = self.stripANSI(parts.joined(separator: " "))
        }
    }

    private func handleException(_ p: [String: Any]) {
        guard let d = p["exceptionDetails"] as? [String: Any] else { return }
        let exc = d["exception"] as? [String: Any]
        let text = exc?["description"] as? String ?? d["text"] as? String ?? "Uncaught exception"
        appendLog(level: .error, text: text, date: Date(), isException: true)
    }

    private func handleLogEntry(_ p: [String: Any]) {
        guard let e = p["entry"] as? [String: Any] else { return }
        let date = Self.num(e["timestamp"]).map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
        appendLog(level: LogLevel(cdp: e["level"] as? String ?? "log"), text: e["text"] as? String ?? "", date: date)
    }

    @discardableResult
    private func appendLog(level: LogLevel, text: String, date: Date, isException: Bool = false, isMarker: Bool = false) -> LogEntry {
        logSeq += 1
        let entry = LogEntry(id: logSeq, date: date, level: level, text: stripANSI(text),
                             screen: isMarker ? nil : currentVisit?.name, isException: isException, isMarker: isMarker)
        logs.append(entry)
        if logs.count > Self.maxLogs { logs.removeFirst(logs.count - Self.maxLogs + 1000) }
        return entry
    }

    private func addMarker(_ text: String) {
        appendLog(level: .info, text: text, date: Date(), isMarker: true)
    }

    private func handleRequest(_ p: [String: Any]) {
        guard let rid = p["requestId"] as? String, let r = p["request"] as? [String: Any] else { return }
        let url = r["url"] as? String ?? ""
        if let existing = requestIndex[rid] { // redirect
            existing.url = url
            return
        }
        reqSeq += 1
        let start = Self.num(p["wallTime"]).map { Date(timeIntervalSince1970: $0) } ?? Date()
        let req = NetworkRequest(id: rid, seq: reqSeq, method: r["method"] as? String ?? "GET", url: url, startDate: start)
        req.startTS = Self.num(p["timestamp"])
        req.requestHeaders = Self.stringDict(r["headers"])
        if let body = r["postData"] as? String, !body.isEmpty {
            req.requestBody = body
        }
        if let v = currentVisit, v.isLive {
            req.visitID = v.id
            req.screenName = v.name
            v.requestIDs.append(rid)
        }
        requestIndex[rid] = req
        requests.append(req)
        networkPulse &+= 1
    }

    private func handleResponse(_ p: [String: Any]) {
        guard let req = requestIndex[p["requestId"] as? String ?? ""], let r = p["response"] as? [String: Any] else { return }
        req.status = (r["status"] as? NSNumber)?.intValue
        req.statusText = r["statusText"] as? String ?? ""
        req.mimeType = r["mimeType"] as? String
        req.responseHeaders = Self.stringDict(r["headers"])
        if let ts = Self.num(p["timestamp"]), let st = req.startTS { req.ttfbMs = max(0, (ts - st) * 1000) }
    }

    private func handleFinished(_ p: [String: Any]) {
        guard let req = requestIndex[p["requestId"] as? String ?? ""] else { return }
        req.durationMs = elapsed(req, p)
        req.encodedSize = (p["encodedDataLength"] as? NSNumber)?.intValue
        req.phase = .done
        scheduleBodyTimeout(req)
    }

    private func handleFailed(_ p: [String: Any]) {
        guard let req = requestIndex[p["requestId"] as? String ?? ""] else { return }
        req.durationMs = elapsed(req, p)
        req.error = p["errorText"] as? String ?? "Failed"
        req.phase = .failed
    }

    private func elapsed(_ req: NetworkRequest, _ p: [String: Any]) -> Double {
        if let ts = Self.num(p["timestamp"]), let st = req.startTS { return max(0, (ts - st) * 1000) }
        return Date().timeIntervalSince(req.received) * 1000
    }

    private func scheduleBodyTimeout(_ req: NetworkRequest) {
        Task {
            await drainBodies()
            try? await Task.sleep(for: .seconds(6))
            if !req.bodyCaptured, req.responseBodyNote == nil {
                req.responseBodyNote = "Body not captured (request was not made through XMLHttpRequest / fetch)"
            }
        }
    }

    /// Pulls bodies captured by the JS-side XHR hook and attaches them to the matching CDP requests.
    private func drainBodies() async {
        guard let c = client else { return }
        let r = await c.send("Runtime.evaluate", ["expression": ScreenTracker.drainBodies, "returnByValue": true, "silent": true])
        let fresh = (((r["result"] as? [String: Any])?["result"] as? [String: Any])?["value"] as? [[String: Any]]) ?? []
        let now = Date()
        let pending = unmatchedBodies.filter { now.timeIntervalSince($0.received) < 15 } + fresh.map { ($0, now) }
        unmatchedBodies = pending.filter { item in
            item.entry["kind"] as? String == "start" ? !attachStart(item.entry) : !attachBody(item.entry)
        }
        retryPendingTags()
    }

    /// Links a JS send-time record (screen tag + call stack) to its CDP request.
    private func attachStart(_ e: [String: Any]) -> Bool {
        let method = (e["method"] as? String ?? "GET").uppercased()
        let urls = Set([e["url"] as? String].compactMap { $0 }.flatMap { [$0, Self.normalize($0)] })
        let t = Self.num(e["t"]).map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
        let candidates = requests.filter {
            !$0.startClaimed && $0.method.uppercased() == method && (urls.contains($0.url) || urls.contains(Self.normalize($0.url)))
                && abs($0.startDate.timeIntervalSince(t)) < 30
        }
        guard let req = candidates.min(by: { abs($0.startDate.timeIntervalSince(t)) < abs($1.startDate.timeIntervalSince(t)) }) else {
            return false
        }
        req.startClaimed = true
        if let stack = e["stack"] as? String, !stack.isEmpty {
            req.stack = stack
            symbolicate(req)
        }
        if let key = e["screenKey"] as? String, !assign(req, toScreenKey: key, at: t) {
            pendingTags.append((req.id, key, t, Date()))
        }
        return true
    }

    /// Moves a request into the visit of the screen it was tagged with.
    @discardableResult
    private func assign(_ req: NetworkRequest, toScreenKey key: String, at t: Date) -> Bool {
        guard let target = visits.last(where: { $0.key == key && $0.start <= t.addingTimeInterval(0.5) })
            ?? visits.last(where: { $0.key == key }) else { return false }
        if let old = visit(req.visitID), old.id != target.id { old.requestIDs.removeAll { $0 == req.id } }
        if !target.requestIDs.contains(req.id) {
            let idx = target.requestIDs.firstIndex { (requestIndex[$0]?.startDate ?? .distantPast) > req.startDate } ?? target.requestIDs.count
            target.requestIDs.insert(req.id, at: idx)
        }
        req.visitID = target.id
        req.screenName = target.name
        req.screenKey = key
        req.attribution = .exact
        return true
    }

    private func retryPendingTags() {
        guard !pendingTags.isEmpty else { return }
        let now = Date()
        pendingTags = pendingTags.filter { item in
            guard now.timeIntervalSince(item.received) < 15, let req = requestIndex[item.requestID] else { return false }
            return !assign(req, toScreenKey: item.key, at: item.t)
        }
    }

    // MARK: - Initiator (call stack → source files via Metro)

    private func symbolicate(_ req: NetworkRequest) {
        guard let stack = req.stack else { return }
        Task { req.initiator = await symbolicateStack(stack) }
    }

    /// Resolves a Hermes stack string to source frames using Metro's /symbolicate endpoint.
    func symbolicateStack(_ stack: String) async -> [StackFrame] {
        guard let url = URL(string: "http://localhost:\(port)/symbolicate") else { return [] }
        let ns = stack as NSString
        let frames: [[String: Any]] = Self.frameRegex.matches(in: stack, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let line = Int(ns.substring(with: m.range(at: 3))), let col = Int(ns.substring(with: m.range(at: 4))) else { return nil }
            return ["methodName": ns.substring(with: m.range(at: 1)), "file": ns.substring(with: m.range(at: 2)),
                    "lineNumber": line, "column": col]
        }
        guard !frames.isEmpty else { return [] }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["stack": frames])
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let out = obj["stack"] as? [[String: Any]] else { return [] }
        return out.compactMap { f in
            guard let file = f["file"] as? String, !file.isEmpty, !file.hasPrefix("http") else { return nil }
            return StackFrame(method: f["methodName"] as? String ?? "anonymous", file: file,
                              line: (f["lineNumber"] as? NSNumber)?.intValue ?? 0,
                              column: (f["column"] as? NSNumber)?.intValue ?? 0)
        }
    }

    // MARK: - Layout

    /// Lets the user pick a mapping JSON, validates it, installs it, and reloads the catalog.
    func loadCatalogJSON() {
        let panel = NSOpenPanel()
        panel.title = "Load component mapping JSON"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let c = try ComponentCatalog.use(url)
            catalog = c
            catalogMessage = "Loaded \(c.summary)"
        } catch {
            catalogMessage = error.localizedDescription
        }
    }

    func unloadCatalog() {
        UserDefaults.standard.removeObject(forKey: "catalogPath")
        catalog = nil
        catalogMessage = nil
    }

    var layoutLibraries: [String] {
        let raw = UserDefaults.standard.string(forKey: "layoutLibraries") ?? ""
        let list = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !list.isEmpty { return list }
        return catalog.map { [$0.package] } ?? []
    }

    private static func evalValue(_ r: [String: Any]) -> Any? {
        ((r["result"] as? [String: Any])?["result"] as? [String: Any])?["value"]
    }

    private static func evalError(_ r: [String: Any]) -> String? {
        if let e = r["error"] as? [String: Any] { return e["message"] as? String }
        let details = (r["result"] as? [String: Any])?["exceptionDetails"] as? [String: Any]
        return ((details?["exception"] as? [String: Any])?["description"] as? String) ?? details?["text"] as? String
    }

    func captureLayout() async {
        guard let c = client, state == .connected else {
            layoutError = "Connect to an app to capture its layout."
            return
        }
        layoutLoading = true
        defer { layoutLoading = false }
        await c.send("Runtime.evaluate", ["expression": LayoutScript.installDetails, "returnByValue": true, "silent": true])
        let r = await c.send("Runtime.evaluate", [
            "expression": LayoutScript.snapshot(libraries: layoutLibraries, includeApp: true),
            "returnByValue": true, "silent": true,
        ])
        guard let v = Self.evalValue(r) as? [String: Any] else {
            layoutError = Self.evalError(r) ?? "Layout snapshot failed"
            return
        }
        if let e = v["error"] as? String {
            layoutError = e
            return
        }
        let win = (v["window"] as? [NSNumber]).map { CGSize(width: $0[0].doubleValue, height: $0[1].doubleValue) } ?? CGSize(width: 390, height: 844)
        let roots = (v["nodes"] as? [[String: Any]] ?? []).compactMap { LayoutNode.parse($0, depth: 0) }
        let previous = layout?.node(selectedLayoutID)
        let snap = LayoutSnapshot(window: win, screen: v["screen"] as? String, roots: roots,
                                  ms: (v["ms"] as? NSNumber)?.intValue ?? 0, truncated: v["truncated"] as? Bool ?? false)
        layoutError = nil
        layout = snap
        await loadTokens() // cheap; picks up a light/dark theme switch
        if let previous {
            let same = snap.flat.filter { $0.matchKey == previous.matchKey }
            selectedLayoutID = same.min { abs($0.rect.minX - previous.rect.minX) + abs($0.rect.minY - previous.rect.minY)
                < abs($1.rect.minX - previous.rect.minX) + abs($1.rect.minY - previous.rect.minY) }?.id
        }
    }

    func layoutDetail(for node: LayoutNode) async -> LayoutDetail? {
        guard let c = client else { return nil }
        let r = await c.send("Runtime.evaluate", ["expression": LayoutScript.details(id: node.id), "returnByValue": true, "silent": true])
        guard let v = Self.evalValue(r) as? [String: Any] else { return nil }
        var json = "{}"
        if let props = v["props"], JSONSerialization.isValidJSONObject(props),
           let d = try? JSONSerialization.data(withJSONObject: props, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            json = String(data: d, encoding: .utf8) ?? "{}"
        }
        var detail = LayoutDetail(propsJSON: json, owners: v["owners"] as? [String] ?? [], source: nil)
        if let styles = v["styles"] as? [String: Any] {
            func host(_ any: Any?) -> LayoutDetail.HostStyle? {
                guard let o = any as? [String: Any] else { return nil }
                return .init(type: o["type"] as? String ?? "View", style: o["style"] as? [String: Any] ?? [:])
            }
            detail.viewStyle = host(styles["view"])
            detail.textStyle = host(styles["text"])
            detail.styleProp = styles["prop"] as? [String: Any] ?? [:]
        }
        if tokens == nil { await loadTokens() }
        if let stack = v["stack"] as? String {
            // React 19 records where the element was created; the first app frame is the JSX call site.
            detail.source = await symbolicateStack(stack).first(where: \.isApp)
        }
        return detail
    }

    // MARK: - Element inspect mode

    func setInspectMode(_ on: Bool) async {
        inspectMode = on
        if on, selectedTab != .layout { selectedTab = .layout }
        await applyInspectMode()
    }

    func applyInspectMode() async {
        guard let c = client, state == .connected else { return }
        let r = await c.send("Runtime.evaluate", ["expression": InspectScript.setMode(inspectMode), "returnByValue": true, "silent": true])
        if let e = (Self.evalValue(r) as? [String: Any])?["error"] as? String ?? Self.evalError(r) {
            layoutError = e
        }
    }

    /// The app reported a tap: re-capture, then select the nearest visible component that contains the touch.
    private func handlePick() async {
        guard inspectMode, let c = client else { return }
        if selectedTab != .layout { selectedTab = .layout }
        await captureLayout()
        guard let snap = layout else { return }
        let r = await c.send("Runtime.evaluate", ["expression": InspectScript.pickChain, "returnByValue": true, "silent": true])
        let v = Self.evalValue(r) as? [String: Any] ?? [:]
        let showApp = UserDefaults.standard.object(forKey: "layoutShowApp") as? Bool ?? true
        let showInternal = UserDefaults.standard.object(forKey: "layoutShowInternal") as? Bool ?? false
        func shown(_ n: LayoutNode) -> Bool { !(n.kind == .app && !showApp) && !(n.isInternal && !showInternal) }

        var picked = (v["ids"] as? [NSNumber] ?? []).lazy.compactMap { snap.node($0.intValue) }.first(where: shown)
        if picked == nil, let x = Self.num(v["x"]), let y = Self.num(v["y"]) {
            // Fallback: smallest visible box under the touch point.
            let pt = CGPoint(x: x, y: y)
            picked = snap.flat.filter { shown($0) && $0.rect.contains(pt) }.min { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }
        }
        guard let picked else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
            selectedLayoutID = picked.id
            pickCount &+= 1
        }
    }

    // MARK: - Design tokens

    func loadTokens() async {
        guard let c = client, state == .connected else { return }
        let r = await c.send("Runtime.evaluate", ["expression": TokenScript.read(libraries: layoutLibraries), "returnByValue": true, "silent": true])
        guard let v = Self.evalValue(r) as? [String: Any], v["error"] == nil else { return }
        let t = DesignTokens(v)
        tokens = t.isEmpty ? nil : t
    }

    /// Opens a source frame in the editor Metro is configured with.
    func openInEditor(_ frame: StackFrame) {
        guard let url = URL(string: "http://localhost:\(port)/open-stack-frame") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["file": frame.file, "lineNumber": frame.line])
        URLSession.shared.dataTask(with: request).resume()
    }

    private func attachBody(_ e: [String: Any]) -> Bool {
        let method = (e["method"] as? String ?? "GET").uppercased()
        let urls = Set([e["url"] as? String, e["origUrl"] as? String].compactMap { $0 }.flatMap { [$0, Self.normalize($0)] })
        let candidates = requests.filter {
            !$0.bodyCaptured && $0.method.uppercased() == method && (urls.contains($0.url) || urls.contains(Self.normalize($0.url)))
        }
        guard !candidates.isEmpty else { return false }
        let started = Self.num(e["t"]).map { Date(timeIntervalSince1970: $0 / 1000) }
        let req = started.flatMap { t in candidates.min { abs($0.startDate.timeIntervalSince(t)) < abs($1.startDate.timeIntervalSince(t)) } }
            ?? candidates[0]
        req.bodyCaptured = true
        if let body = e["body"] as? String {
            req.responseBody = body
            req.responseBodyNote = (e["truncated"] as? Bool == true) ? "Body truncated to 2,000,000 characters" : nil
        } else {
            req.responseBodyNote = e["note"] as? String ?? "Empty body"
        }
        return true
    }

    private static func normalize(_ url: String) -> String {
        URL(string: url)?.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? url
    }

    // MARK: - Screen journey

    private func installScreenTracker() async {
        guard let c = client else { return }
        await c.send("Runtime.evaluate", ["expression": ScreenTracker.bodyHook, "returnByValue": true, "silent": true])
        let r = await c.send("Runtime.evaluate", ["expression": ScreenTracker.script, "returnByValue": true, "silent": true])
        if let value = ((r["result"] as? [String: Any])?["result"] as? [String: Any])?["value"] as? [String: Any] {
            applyScreen(value)
        }
    }

    private func applyScreen(_ o: [String: Any]) {
        guard let name = o["name"] as? String, let key = o["key"] as? String else { return }
        let params = o["params"] as? String
        if let cur = currentVisit, cur.isLive, cur.key == key {
            if cur.params != params {
                // Same screen, new params (navigation.setParams or navigate to the same route)
                if cur.params != nil || !cur.paramUpdates.isEmpty { cur.paramUpdates.append((Date(), params)) }
                cur.params = params
            }
            return
        }
        let previous = currentVisit?.isLive == true ? currentVisit : nil
        closeVisit()
        let start = Self.num(o["t"]).map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
        let visit = ScreenVisit(name: name, key: key, path: o["path"] as? [String] ?? [name], start: start)
        visit.params = params

        // Requests that arrived after the real navigation time but before we heard about it belong to the new screen.
        if let previous {
            let moved = previous.requestIDs.filter {
                guard let r = requestIndex[$0], r.attribution == .estimated else { return false }
                return r.startDate >= start
            }
            if !moved.isEmpty {
                previous.requestIDs.removeAll { moved.contains($0) }
                visit.requestIDs = moved
                for id in moved {
                    requestIndex[id]?.visitID = visit.id
                    requestIndex[id]?.screenName = name
                }
            }
        }

        withAnimation(.spring(response: 0.5, dampingFraction: 0.75)) {
            visits.append(visit)
            if followLiveScreen { selectedVisitID = visit.id }
        }
        retryPendingTags()
        if selectedTab == .layout {
            Task {
                try? await Task.sleep(for: .milliseconds(900)) // let the new screen render
                await captureLayout()
            }
        }
    }

    private func closeVisit() {
        if let v = currentVisit, v.isLive { v.end = Date() }
    }

    // MARK: - Context for Claude

    func context(for visit: ScreenVisit) -> String {
        Export.visitMarkdown(visit, requests: requests(in: visit), logs: logs(in: visit))
    }

    func recentErrorsContext() -> String {
        let errs = logs.filter { $0.level == .error }.suffix(25)
        let failed = requests.filter(\.isError).suffix(15)
        var s = "## Recent console errors (\(errs.count))\n"
        for e in errs { s += "- [\(Fmt.time.string(from: e.date))] [\(e.screen ?? "?")] \(Export.truncate(e.text, 1500))\n" }
        s += "\n## Failed / 4xx-5xx requests (\(failed.count))\n"
        for r in failed { s += Export.markdown(r, bodyLimit: 2500) + "\n" }
        return s
    }

    func recentLogsContext(_ n: Int = 100) -> String {
        "## Last \(n) console entries\n" + logs.suffix(n).map(Export.logLine).joined(separator: "\n")
    }

    func requestsSummaryContext() -> String {
        var s = "## All captured requests (\(requests.count))\n| # | Screen | Method | Status | Duration | TTFB | URL |\n|---|---|---|---|---|---|---|\n"
        for r in requests.suffix(200) {
            s += "| \(r.seq) | \(r.screenName ?? "-") | \(r.method) | \(r.statusLabel) | \(Fmt.ms(r.durationMs)) | \(Fmt.ms(r.ttfbMs)) | \(r.url) |\n"
        }
        return s
    }

    // MARK: - Export

    func exportJSONL() {
        let panel = NSSavePanel()
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "rn-capture-\(stamp).jsonl"
        panel.allowedContentTypes = [UTType(filenameExtension: "jsonl") ?? .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var rows: [[String: Any]] = []
        for v in visits {
            rows.append(["kind": "screen", "t": iso.string(from: v.start), "name": v.name, "path": v.path,
                         "dwellMs": Int(v.dwell * 1000), "requestIds": v.requestIDs])
        }
        for l in logs {
            rows.append(["kind": l.isMarker ? "marker" : "console", "t": iso.string(from: l.date),
                         "level": l.level.rawValue, "text": l.text, "screen": nn(l.screen)])
        }
        for r in requests {
            var d = Export.dict(r)
            d["kind"] = "request"
            rows.append(d)
        }
        let lines = rows.compactMap { row -> String? in
            guard let data = try? JSONSerialization.data(withJSONObject: row, options: [.withoutEscapingSlashes]) else { return nil }
            return String(data: data, encoding: .utf8)
        }
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - Helpers

    private func stripANSI(_ s: String) -> String {
        guard s.contains("\u{1B}") else { return s }
        return Self.ansi.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
    }

    static func num(_ any: Any?) -> Double? { (any as? NSNumber)?.doubleValue }

    static func stringDict(_ any: Any?) -> [String: String] {
        (any as? [String: Any])?.reduce(into: [String: String]()) { $0[$1.key] = "\($1.value)" } ?? [:]
    }

    static func describe(_ a: [String: Any]) -> String {
        if let v = a["value"] {
            if let s = v as? String { return s }
            if v is NSNull { return "null" }
            if let d = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed]),
               let s = String(data: d, encoding: .utf8) { return s }
            return "\(v)"
        }
        if let u = a["unserializableValue"] as? String { return u }
        if a["type"] as? String == "undefined" { return "undefined" }
        return a["description"] as? String ?? a["type"] as? String ?? ""
    }
}

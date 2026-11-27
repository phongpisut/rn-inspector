import AppKit
import Foundation

func copyToPasteboard(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
}

enum Fmt {
    static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    static let shortTime: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static func ms(_ v: Double?) -> String {
        guard let v else { return "—" }
        if v >= 10_000 { return String(format: "%.1fs", v / 1000) }
        if v >= 1000 { return String(format: "%.2fs", v / 1000) }
        return String(format: "%.0fms", v)
    }

    static func seconds(_ t: TimeInterval) -> String {
        if t < 60 { return String(format: "%.1fs", t) }
        let m = Int(t) / 60, s = Int(t) % 60
        return "\(m)m \(s)s"
    }

    static func bytes(_ n: Int?) -> String {
        guard let n else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
    }

    /// Order-preserving JSON pretty printer (JSONSerialization would reorder keys).
    static func prettyJSON(_ s: String?) -> String? {
        guard let s, let first = s.first(where: { !$0.isWhitespace }), first == "{" || first == "[" else { return nil }
        guard let d = s.data(using: .utf8), (try? JSONSerialization.jsonObject(with: d)) != nil else { return nil }
        return reindent(s)
    }

    static func pretty(_ s: String?) -> String { prettyJSON(s) ?? s ?? "" }

    private static func reindent(_ s: String) -> String {
        let chars = Array(s.unicodeScalars)
        var out = String.UnicodeScalarView()
        out.reserveCapacity(chars.count * 2)
        var indent = 0, inString = false, escaped = false, i = 0
        func newline() {
            out.append("\n")
            for _ in 0..<(indent * 2) { out.append(" ") }
        }
        func isWS(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\n" || c == "\t" || c == "\r" }
        while i < chars.count {
            let c = chars[i]
            if inString {
                out.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                i += 1
                continue
            }
            switch c {
            case "\"":
                inString = true
                out.append(c)
            case "{", "[":
                var j = i + 1
                while j < chars.count, isWS(chars[j]) { j += 1 }
                if j < chars.count, chars[j] == "}" || chars[j] == "]" {
                    out.append(c)
                    out.append(chars[j])
                    i = j + 1
                    continue
                }
                out.append(c)
                indent += 1
                newline()
            case "}", "]":
                indent = max(0, indent - 1)
                newline()
                out.append(c)
            case ",":
                out.append(c)
                newline()
            case ":":
                out.append(":")
                out.append(" ")
            default:
                if !isWS(c) { out.append(c) }
            }
            i += 1
        }
        return String(out)
    }
}

enum Export {
    static func truncate(_ s: String, _ limit: Int) -> String {
        s.count > limit ? String(s.prefix(limit)) + "\n… (truncated, \(s.count) chars total)" : s
    }

    static func headersText(_ h: [String: String]) -> String {
        h.sorted { $0.key.lowercased() < $1.key.lowercased() }.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
    }

    static func curl(_ r: NetworkRequest) -> String {
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        var lines = [r.method == "GET" ? "curl \(q(r.url))" : "curl -X \(r.method) \(q(r.url))"]
        for (k, v) in r.requestHeaders.sorted(by: { $0.key < $1.key }) { lines.append("-H \(q("\(k): \(v)"))") }
        if let b = r.requestBody, !b.isEmpty { lines.append("--data-raw \(q(b))") }
        return lines.joined(separator: " \\\n  ")
    }

    static func requestText(_ r: NetworkRequest) -> String {
        var s = "\(r.method) \(r.url)\n\(headersText(r.requestHeaders))"
        if let b = r.requestBody, !b.isEmpty { s += "\n\n" + Fmt.pretty(b) }
        return s
    }

    static func responseText(_ r: NetworkRequest) -> String {
        var s = "\(r.statusLabel)\n\(headersText(r.responseHeaders))"
        if let b = r.responseBody { s += "\n\n" + Fmt.pretty(b) }
        return s
    }

    static func markdown(_ r: NetworkRequest, bodyLimit: Int = .max) -> String {
        func fence(_ body: String) -> String {
            let lang = Fmt.prettyJSON(body) != nil ? "json" : ""
            return "```\(lang)\n\(truncate(Fmt.pretty(body), bodyLimit))\n```"
        }
        var s = "### \(r.method) \(r.url)\n"
        s += "- **Status:** \(r.statusLabel)\(r.error.map { " — \($0)" } ?? "")\n"
        s += "- **Duration:** \(Fmt.ms(r.durationMs)) (TTFB \(Fmt.ms(r.ttfbMs))) · **Size:** \(Fmt.bytes(r.encodedSize))\n"
        s += "- **Started:** \(Fmt.time.string(from: r.startDate))\(r.screenName.map { " · **Screen:** \($0)\(r.attribution == .exact ? "" : " (estimated)")" } ?? "")\n"
        let appFrames = r.initiator.filter(\.isApp).prefix(6)
        if !appFrames.isEmpty {
            s += "- **Called from:**\n" + appFrames.map { "  - `\($0.method)` \($0.displayPath):\($0.line)" }.joined(separator: "\n") + "\n"
        }
        s += "\n"
        if !r.requestHeaders.isEmpty { s += "**Request headers**\n```http\n\(headersText(r.requestHeaders))\n```\n" }
        if let b = r.requestBody, !b.isEmpty { s += "**Request body**\n\(fence(b))\n" }
        if !r.responseHeaders.isEmpty { s += "**Response headers**\n```http\n\(headersText(r.responseHeaders))\n```\n" }
        if let b = r.responseBody { s += "**Response body**\n\(fence(b))\n" } else if let n = r.responseBodyNote { s += "_\(n)_\n" }
        return s
    }

    static func dict(_ r: NetworkRequest) -> [String: Any] {
        [
            "id": r.id, "method": r.method, "url": r.url,
            "startedAt": ISO8601DateFormatter().string(from: r.startDate),
            "screen": nn(r.screenName),
            "status": nn(r.status), "statusText": r.statusText,
            "durationMs": nn(r.durationMs), "ttfbMs": nn(r.ttfbMs),
            "size": nn(r.encodedSize), "error": nn(r.error),
            "request": ["headers": r.requestHeaders, "body": nn(r.requestBody)],
            "response": ["headers": r.responseHeaders, "mimeType": nn(r.mimeType), "body": nn(r.responseBody)],
        ]
    }

    static func json(_ r: NetworkRequest) -> String {
        var d = dict(r)
        // Inline JSON bodies as objects so the copy is readable.
        for side in ["request", "response"] {
            if var part = d[side] as? [String: Any], let body = part["body"] as? String,
               let data = body.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) {
                part["body"] = obj
                d[side] = part
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    static func logLine(_ l: LogEntry) -> String {
        if l.isMarker { return "——— \(l.text) ———" }
        return "[\(Fmt.time.string(from: l.date))] \(l.level.rawValue.uppercased())\(l.screen.map { " [\($0)]" } ?? "") \(l.text)"
    }

    static func visitMarkdown(_ v: ScreenVisit, requests: [NetworkRequest], logs: [LogEntry]) -> String {
        var s = "## Screen: \(v.name)\n"
        s += "- **Navigation path:** \(v.path.joined(separator: " › "))\n"
        s += "- **Entered:** \(Fmt.time.string(from: v.start)) · **Time on screen:** \(Fmt.seconds(v.dwell))\(v.isLive ? " (still active)" : "")\n\n"
        if let p = v.params {
            s += "### Route params\n```json\n\(truncate(Fmt.prettyJSON(p) ?? p, 4000))\n```\n\n"
        }
        s += "### API calls (\(requests.count))\n"
        if !requests.isEmpty {
            s += "| # | +Offset | Method | Status | Duration | TTFB | URL |\n|---|---|---|---|---|---|---|\n"
            for (i, r) in requests.enumerated() {
                let offset = r.startDate.timeIntervalSince(v.start) * 1000
                s += "| \(i + 1) | +\(Fmt.ms(max(0, offset))) | \(r.method) | \(r.statusLabel) | \(Fmt.ms(r.durationMs)) | \(Fmt.ms(r.ttfbMs)) | \(r.url) |\n"
            }
            s += "\n### Request / response details (bodies truncated to 2,000 chars)\n"
            for r in requests { s += markdown(r, bodyLimit: 2000) + "\n" }
        }
        let tail = logs.suffix(60)
        if !tail.isEmpty {
            s += "### Console during this screen (last \(tail.count))\n```\n" + tail.map(logLine).joined(separator: "\n") + "\n```\n"
        }
        return s
    }
}

/// Optional → JSON value (NSNull when nil).
func nn(_ v: Any?) -> Any { v ?? NSNull() }

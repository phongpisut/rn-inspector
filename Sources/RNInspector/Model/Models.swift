import Foundation
import SwiftUI

struct CDPTarget: Identifiable, Hashable, Decodable {
    let id: String
    let title: String
    let appId: String?
    let deviceName: String?
    let description: String?
    let webSocketDebuggerUrl: String?

    var displayName: String { deviceName ?? title }
}

enum AppTab: String, CaseIterable, Identifiable {
    case console = "Console"
    case network = "Network"
    case journey = "Journey"
    case layout = "Layout"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .console: "terminal"
        case .network: "arrow.up.arrow.down"
        case .journey: "map"
        case .layout: "square.on.square.dashed"
        }
    }
}

enum LogLevel: String, CaseIterable, Identifiable {
    case log, info, warn, error, debug

    var id: String { rawValue }

    init(cdp: String) {
        switch cdp {
        case "warning", "warn": self = .warn
        case "error", "assert": self = .error
        case "info": self = .info
        case "debug", "trace", "verbose": self = .debug
        default: self = .log
        }
    }

    var label: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .log: Theme.text2
        case .info: Theme.blue
        case .warn: Theme.yellow
        case .error: Theme.red
        case .debug: Theme.purple
        }
    }

    var icon: String {
        switch self {
        case .log: "chevron.right"
        case .info: "info.circle.fill"
        case .warn: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        case .debug: "ladybug.fill"
        }
    }
}

@Observable
final class LogEntry: Identifiable {
    let id: Int
    let date: Date
    let received = Date()
    let level: LogLevel
    var text: String
    let screen: String?
    let isException: Bool
    let isMarker: Bool

    init(id: Int, date: Date, level: LogLevel, text: String, screen: String?, isException: Bool = false, isMarker: Bool = false) {
        self.id = id
        self.date = date
        self.level = level
        self.text = text
        self.screen = screen
        self.isException = isException
        self.isMarker = isMarker
    }

    var isFresh: Bool { Date().timeIntervalSince(received) < 1.2 }
}

@Observable
final class NetworkRequest: Identifiable {
    enum Phase { case pending, done, failed }

    let id: String
    let seq: Int
    var method: String
    var url: String
    var requestHeaders: [String: String] = [:]
    var requestBody: String?
    let startDate: Date
    let received = Date()
    var startTS: Double?
    var status: Int?
    var statusText = ""
    var mimeType: String?
    var responseHeaders: [String: String] = [:]
    var responseBody: String?
    var responseBodyNote: String?
    var bodyCaptured = false
    /// How the screen was attributed: tagged inside JS at send time (exact) or estimated from timestamps.
    var attribution: Attribution = .estimated
    var screenKey: String?
    var startClaimed = false
    var stack: String?
    /// Symbolicated call stack (source files), filled in asynchronously via Metro.
    var initiator: [StackFrame] = []
    var ttfbMs: Double?
    var durationMs: Double?
    var encodedSize: Int?
    var error: String?
    var visitID: UUID?
    var screenName: String?
    var phase: Phase = .pending

    init(id: String, seq: Int, method: String, url: String, startDate: Date) {
        self.id = id
        self.seq = seq
        self.method = method
        self.url = url
        self.startDate = startDate
    }

    var host: String { URLComponents(string: url)?.host ?? "" }

    var path: String {
        guard let c = URLComponents(string: url) else { return url }
        var p = c.path.isEmpty ? "/" : c.path
        if let q = c.percentEncodedQuery, !q.isEmpty { p += "?" + q }
        return p
    }

    var queryItems: [URLQueryItem] { URLComponents(string: url)?.queryItems ?? [] }

    var isError: Bool { phase == .failed || (status ?? 0) >= 400 }

    var statusLabel: String {
        if phase == .failed { return "Failed" }
        guard let status else { return "Pending" }
        return statusText.isEmpty ? "\(status)" : "\(status) \(statusText)"
    }

    var isFresh: Bool { Date().timeIntervalSince(received) < 1.2 }

    /// First frame that belongs to the app's own code (not node_modules).
    var appFrame: StackFrame? { initiator.first(where: \.isApp) }
}

enum Attribution { case exact, estimated }

struct StackFrame: Hashable {
    let method: String
    let file: String
    let line: Int
    let column: Int

    var isApp: Bool { !file.contains("/node_modules/") }
    var fileName: String { (file as NSString).lastPathComponent }
    var displayPath: String {
        guard let dir = UserDefaults.standard.string(forKey: "claudeWorkDir"), !dir.isEmpty else { return file }
        let root = dir.hasSuffix("/") ? dir : dir + "/"
        return file.hasPrefix(root) ? String(file.dropFirst(root.count)) : file
    }
    var short: String { "\(method) · \(fileName):\(line)" }
}

@Observable
final class ScreenVisit: Identifiable {
    let id = UUID()
    let name: String
    let key: String
    let path: [String]
    let start: Date
    var end: Date?
    var requestIDs: [String] = []
    /// Route params as received by the screen (JSON string), updated when the screen calls setParams.
    var params: String?
    var paramUpdates: [(date: Date, params: String?)] = []

    init(name: String, key: String, path: [String], start: Date) {
        self.name = name
        self.key = key
        self.path = path
        self.start = start
    }

    var isLive: Bool { end == nil }
    var dwell: TimeInterval { (end ?? Date()).timeIntervalSince(start) }
}

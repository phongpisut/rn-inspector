import Foundation
import SwiftUI

struct LayoutNode: Identifiable, Hashable {
    enum Kind: String { case lib, app }

    let id: Int
    let kind: Kind
    let name: String
    let gen: String?
    let isPublic: Bool
    let path: String
    let rect: CGRect
    let text: String?
    let props: [String: Any]
    let depth: Int
    var children: [LayoutNode]

    static func == (a: LayoutNode, b: LayoutNode) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    var isInternal: Bool { kind == .lib && !isPublic }

    var badge: String {
        switch kind {
        case .app: "APP"
        case .lib: (gen ?? "lib").uppercased() + (isPublic ? "" : "·int")
        }
    }

    var color: Color {
        if kind == .app { return Theme.blue }
        if isInternal { return Theme.text3 }
        return gen == "v1" ? Theme.yellow : Theme.green
    }

    var sizeLabel: String { "\(Int(rect.width.rounded()))×\(Int(rect.height.rounded()))" }

    /// Stable-ish identity across re-captures (ids are per snapshot).
    var matchKey: String { "\(name)|\(path)" }

    var propsJSON: String {
        guard JSONSerialization.isValidJSONObject(props),
              let d = try? JSONSerialization.data(withJSONObject: props, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(data: d, encoding: .utf8) ?? "{}"
    }

    static func parse(_ o: [String: Any], depth: Int) -> LayoutNode? {
        guard let id = (o["id"] as? NSNumber)?.intValue, let r = o["rect"] as? [NSNumber], r.count == 4 else { return nil }
        let children = (o["children"] as? [[String: Any]] ?? []).compactMap { parse($0, depth: depth + 1) }
        return LayoutNode(
            id: id,
            kind: Kind(rawValue: o["kind"] as? String ?? "app") ?? .app,
            name: o["name"] as? String ?? "?",
            gen: o["gen"] as? String,
            isPublic: o["pub"] as? Bool ?? false,
            path: o["path"] as? String ?? "",
            rect: CGRect(x: r[0].doubleValue, y: r[1].doubleValue, width: r[2].doubleValue, height: r[3].doubleValue),
            text: (o["text"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            props: o["props"] as? [String: Any] ?? [:],
            depth: depth,
            children: children)
    }
}

struct LayoutSnapshot {
    let window: CGSize
    let screen: String?
    let roots: [LayoutNode]
    let flat: [LayoutNode]
    let takenAt: Date
    let ms: Int
    let truncated: Bool

    init(window: CGSize, screen: String?, roots: [LayoutNode], ms: Int, truncated: Bool) {
        self.window = window
        self.screen = screen
        self.roots = roots
        var flat: [LayoutNode] = []
        func walk(_ ns: [LayoutNode]) { for n in ns { flat.append(n); walk(n.children) } }
        walk(roots)
        self.flat = flat
        self.takenAt = Date()
        self.ms = ms
        self.truncated = truncated
    }

    func node(_ id: Int?) -> LayoutNode? { id.flatMap { id in flat.first { $0.id == id } } }

    /// Indented outline, compact enough to hand to Claude.
    func outline(includeApp: Bool = true, includeInternal: Bool = false) -> String {
        var lines = ["Screen: \(screen ?? "?") · window \(Int(window.width))×\(Int(window.height)) · rect = [x, y, w, h]"]
        func walk(_ ns: [LayoutNode], _ indent: Int) {
            for n in ns {
                let hidden = (n.kind == .app && !includeApp) || (n.isInternal && !includeInternal)
                if !hidden {
                    var line = String(repeating: "  ", count: indent) + "\(n.badge) \(n.name) [\(Int(n.rect.minX)), \(Int(n.rect.minY)), \(Int(n.rect.width)), \(Int(n.rect.height))]"
                    if let t = n.text { line += " \"\(t.prefix(60))\"" }
                    let keys = n.props.keys.filter { !["children", "style", "onPress", "testID"].contains($0) }.sorted().prefix(6)
                    let parts = keys.compactMap { k -> String? in
                        let v = n.props[k]
                        if let s = v as? String { return "\(k)=\"\(s.prefix(40))\"" }
                        if let num = v as? NSNumber { return "\(k)=\(num)" }
                        return nil
                    }
                    if !parts.isEmpty { line += " {" + parts.joined(separator: ", ") + "}" }
                    if n.kind == .app { line += " (\(n.path))" }
                    lines.append(line)
                }
                walk(n.children, hidden ? indent : indent + 1)
            }
        }
        walk(roots, 0)
        return lines.joined(separator: "\n")
    }
}

struct LayoutDetail {
    struct HostStyle {
        let type: String
        let style: [String: Any]
    }

    var propsJSON: String
    var owners: [String]
    var source: StackFrame?
    /// Outermost host view of the component and its first text node (flattened styles).
    var viewStyle: HostStyle?
    var textStyle: HostStyle?
    /// The component's own `style` prop, flattened.
    var styleProp: [String: Any] = [:]
}

// MARK: - Component catalog (generated by scripts/gen-catalog.mjs)

struct ComponentCatalog: Decodable {
    struct Prop: Decodable, Hashable {
        let name: String
        let type: String
        let optional: Bool
        let doc: String?
        let deprecated: Bool?
    }

    struct Migration: Decodable {
        let v2: [String]?
        let confidence: String?
        let note: String?
    }

    struct Entry: Decodable {
        let module: String
        let `import`: String
        let propsType: String?
        let extends: [String]?
        let props: [Prop]
        let docsPath: String?
        let docsVerified: Bool?
        let migration: Migration?
    }

    let package: String
    let version: String
    let docsBase: String?
    let v1: [String: Entry]
    let v2: [String: Entry]

    func entry(gen: String?, name: String) -> Entry? {
        let table = gen == "v1" ? v1 : v2
        return table[name] ?? table[String(name.split(separator: ".").first ?? "")]
    }

    func docsURL(_ e: Entry) -> URL? {
        guard let base = docsBase, let p = e.docsPath else { return nil }
        return URL(string: base.hasSuffix("/") ? base + p : base + "/" + p)
    }

    /// Validates `url` as a catalog and remembers its path. Nothing is copied: the file stays wherever the user keeps it.
    static func use(_ url: URL) throws -> ComponentCatalog {
        let data = try Data(contentsOf: url)
        let catalog: ComponentCatalog
        do { catalog = try JSONDecoder().decode(ComponentCatalog.self, from: data) } catch {
            throw NSError(domain: "RNInspector", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "\(url.lastPathComponent) isn't a component catalog (see catalog/example.json). \(error.localizedDescription)"])
        }
        UserDefaults.standard.set(url.path, forKey: "catalogPath")
        return catalog
    }

    static var currentPath: String? {
        let s = UserDefaults.standard.string(forKey: "catalogPath") ?? ""
        return s.isEmpty ? nil : (s as NSString).expandingTildeInPath
    }

    var summary: String { "\(package) \(version) · \(v2.count) v2 / \(v1.count) v1" }

    /// No default/bundled catalog: only the JSON the user explicitly loaded (Settings → Load JSON…).
    static func load() -> ComponentCatalog? {
        guard let path = currentPath, let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        return try? JSONDecoder().decode(ComponentCatalog.self, from: data)
    }
}

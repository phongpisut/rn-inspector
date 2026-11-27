import Foundation
import SwiftUI

/// Design tokens read from the running app (see `TokenScript`).
struct DesignTokens {
    struct Num { let name: String; let value: Double }
    struct Font { let variant: String; let fontSize: Double?; let lineHeight: Double?; let fontFamily: String? }
    struct ColorToken { let name: String; let rgba: RGBA }

    var mode: String?
    var hasV2 = false
    /// group ("gap", "padding", "content", "section") → tokens, written the way code references them.
    var spacing: [String: [Num]] = [:]
    var radius: [Num] = []
    var sizes: [Num] = []
    var fonts: [Font] = []
    var themeColors: [ColorToken] = []
    var paletteColors: [ColorToken] = []

    init() {}

    init(_ o: [String: Any]) {
        mode = o["mode"] as? String
        hasV2 = (o["found"] as? [String: Any])?["v2"] as? Bool ?? false
        if let sp = o["spacing"] as? [String: Any] {
            for (group, v) in sp {
                spacing[group] = Self.nums(v as? [String: Any]) { "spacing.\(group)\(Self.key($0))" }
            }
        }
        radius = Self.nums(o["radius"] as? [String: Any]) { "radius\(Self.key($0))" }
        sizes = Self.nums(o["componentSize"] as? [String: Any]) { "componentSize\(Self.key($0))" }
        let styles = o["fontStyles"] as? [String: Any] ?? [:]
        fonts = (o["fontVariant"] as? [String: Any] ?? [:]).compactMap { variant, legacy in
            guard let key = legacy as? String, let s = styles[key] as? [String: Any] else { return nil }
            return Font(variant: variant, fontSize: (s["fontSize"] as? NSNumber)?.doubleValue,
                        lineHeight: (s["lineHeight"] as? NSNumber)?.doubleValue, fontFamily: s["fontFamily"] as? String)
        }.sorted { $0.variant < $1.variant }
        themeColors = Self.colors(o["theme"] as? [String: Any])
        paletteColors = Self.colors(o["palette"] as? [String: Any])
    }

    var isEmpty: Bool { spacing.isEmpty && radius.isEmpty && sizes.isEmpty && fonts.isEmpty && themeColors.isEmpty && paletteColors.isEmpty }

    private static func key(_ k: String) -> String {
        k.range(of: #"^[A-Za-z_$][\w$]*$"#, options: .regularExpression) != nil ? ".\(k)" : "['\(k)']"
    }

    private static func nums(_ d: [String: Any]?, name: (String) -> String) -> [Num] {
        (d ?? [:]).compactMap { k, v in (v as? NSNumber).map { Num(name: name(k), value: $0.doubleValue) } }
            .sorted { $0.value < $1.value || ($0.value == $1.value && $0.name < $1.name) }
    }

    private static func colors(_ d: [String: Any]?) -> [ColorToken] {
        (d ?? [:]).compactMap { k, v in (v as? String).flatMap(RGBA.parse).map { ColorToken(name: k, rgba: $0) } }
            .sorted { $0.name.count < $1.name.count || ($0.name.count == $1.name.count && $0.name < $1.name) }
    }
}

struct RGBA: Hashable {
    var r: Int, g: Int, b: Int, a: Int

    var hex: String {
        a == 255 ? String(format: "#%02X%02X%02X", r, g, b) : String(format: "#%02X%02X%02X%02X", r, g, b, a)
    }
    var color: Color { Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255) }

    func distance(_ o: RGBA) -> Double {
        let dr = Double(r - o.r), dg = Double(g - o.g), db = Double(b - o.b), da = Double(a - o.a)
        return (dr * dr * 0.3 + dg * dg * 0.59 + db * db * 0.11 + da * da * 0.5).squareRoot()
    }

    static func parse(_ raw: String) -> RGBA? {
        let s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if s == "transparent" { return RGBA(r: 0, g: 0, b: 0, a: 0) }
        if s == "white" { return RGBA(r: 255, g: 255, b: 255, a: 255) }
        if s == "black" { return RGBA(r: 0, g: 0, b: 0, a: 255) }
        if s.hasPrefix("#") {
            var h = String(s.dropFirst())
            if h.count == 3 || h.count == 4 { h = h.map { "\($0)\($0)" }.joined() }
            guard h.count == 6 || h.count == 8, let v = UInt64(h, radix: 16) else { return nil }
            return h.count == 6
                ? RGBA(r: Int(v >> 16 & 0xFF), g: Int(v >> 8 & 0xFF), b: Int(v & 0xFF), a: 255)
                : RGBA(r: Int(v >> 24 & 0xFF), g: Int(v >> 16 & 0xFF), b: Int(v >> 8 & 0xFF), a: Int(v & 0xFF))
        }
        if s.hasPrefix("rgb") {
            guard let open = s.firstIndex(of: "("), let close = s.lastIndex(of: ")") else { return nil }
            let parts = s[s.index(after: open)..<close].split { $0 == "," || $0 == " " || $0 == "/" }.compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count >= 3 else { return nil }
            let a = parts.count > 3 ? parts[3] : 1
            return RGBA(r: Int(parts[0].rounded()), g: Int(parts[1].rounded()), b: Int(parts[2].rounded()), a: Int((a * 255).rounded()))
        }
        return nil
    }
}

/// One style property mapped to the design system.
struct TokenMatch: Identifiable {
    enum Status { case token, off, raw }

    let id = UUID()
    let prop: String
    let value: String
    let status: Status
    /// Exact token references (best first).
    let tokens: [String]
    /// Closest token when the value is off-token.
    let nearest: String?
    let swatch: Color?
}

enum StyleTokenMapper {
    static let colorKeys: Set<String> = ["color", "backgroundColor", "borderColor", "borderTopColor", "borderBottomColor",
                                         "borderLeftColor", "borderRightColor", "borderStartColor", "borderEndColor",
                                         "tintColor", "shadowColor", "textDecorationColor", "overlayColor", "textShadowColor"]
    static let sizeKeys: Set<String> = ["width", "height", "minWidth", "minHeight", "maxWidth", "maxHeight"]

    static func isSpacing(_ k: String) -> Bool { k.hasPrefix("padding") || k.hasPrefix("margin") || k == "gap" || k == "rowGap" || k == "columnGap" }
    static func isRadius(_ k: String) -> Bool { k.hasPrefix("border") && k.hasSuffix("Radius") }

    /// Spacing groups to search, most fitting first.
    static func spacingGroups(_ k: String) -> [String] {
        if k.hasSuffix("Gap") || k == "gap" { return ["gap", "content", "padding", "section"] }
        if k.hasPrefix("padding") { return ["padding", "content", "gap", "section"] }
        return ["content", "section", "gap", "padding"]
    }

    static func map(style: [String: Any], tokens: DesignTokens) -> [TokenMatch] {
        var rows: [TokenMatch] = []
        let ordered = style.keys.sorted { order($0) < order($1) || (order($0) == order($1) && $0 < $1) }
        for k in ordered {
            let v = style[k]
            let text = describe(v)
            if colorKeys.contains(k), let s = v as? String, let c = RGBA.parse(s) {
                rows.append(color(k, text, c, tokens))
            } else if let num = v as? NSNumber, !isBool(num) {
                let n = num.doubleValue
                if isSpacing(k) {
                    let candidates = spacingGroups(k).flatMap { tokens.spacing[$0] ?? [] }
                    rows.append(numeric(k, text, n, candidates))
                } else if isRadius(k) {
                    rows.append(numeric(k, text, n, tokens.radius))
                } else if sizeKeys.contains(k) {
                    rows.append(numeric(k, text, n, tokens.sizes))
                } else {
                    rows.append(TokenMatch(prop: k, value: text, status: .raw, tokens: [], nearest: nil, swatch: nil))
                }
            } else {
                rows.append(TokenMatch(prop: k, value: text, status: .raw, tokens: [], nearest: nil, swatch: nil))
            }
        }
        if let font = typography(style, tokens) { rows.insert(font, at: 0) }
        return rows
    }

    /// Measured frame vs. componentSize.
    static func frame(_ rect: CGRect, tokens: DesignTokens) -> [TokenMatch] {
        guard !tokens.sizes.isEmpty else { return [] }
        return [("width", rect.width), ("height", rect.height)].map { k, v in
            let r = (v * 10).rounded() / 10
            return numeric("frame." + k, fmt(r), r, tokens.sizes)
        }
    }

    private static func order(_ k: String) -> Int {
        if k.hasPrefix("font") || k == "lineHeight" || k == "letterSpacing" || k == "color" { return 0 }
        if colorKeys.contains(k) { return 1 }
        if sizeKeys.contains(k) { return 2 }
        if isSpacing(k) { return 3 }
        if isRadius(k) || k.hasPrefix("border") { return 4 }
        return 5
    }

    private static func color(_ k: String, _ text: String, _ c: RGBA, _ t: DesignTokens) -> TokenMatch {
        let exact = t.themeColors.filter { $0.rgba == c }.map(\.name) + t.paletteColors.filter { $0.rgba == c }.map(\.name)
        if !exact.isEmpty || (t.themeColors.isEmpty && t.paletteColors.isEmpty) {
            return TokenMatch(prop: k, value: text, status: exact.isEmpty ? .raw : .token, tokens: Array(exact.prefix(4)), nearest: nil, swatch: c.color)
        }
        let all = t.paletteColors.isEmpty ? t.themeColors : t.paletteColors
        let near = all.min { $0.rgba.distance(c) < $1.rgba.distance(c) }
        return TokenMatch(prop: k, value: text, status: .off, tokens: [],
                          nearest: near.map { "\($0.name) \($0.rgba.hex)" }, swatch: c.color)
    }

    private static func numeric(_ k: String, _ text: String, _ n: Double, _ candidates: [DesignTokens.Num]) -> TokenMatch {
        guard !candidates.isEmpty else { return TokenMatch(prop: k, value: text, status: .raw, tokens: [], nearest: nil, swatch: nil) }
        let exact = candidates.filter { abs($0.value - n) < 0.01 }.map(\.name)
        if !exact.isEmpty { return TokenMatch(prop: k, value: text, status: .token, tokens: Array(exact.prefix(3)), nearest: nil, swatch: nil) }
        let near = candidates.min { abs($0.value - n) < abs($1.value - n) }
        return TokenMatch(prop: k, value: text, status: .off, tokens: [], nearest: near.map { "\($0.name) (\(fmt($0.value)))" }, swatch: nil)
    }

    /// fontSize + lineHeight (+ fontFamily) → v2 Text variant.
    private static func typography(_ s: [String: Any], _ t: DesignTokens) -> TokenMatch? {
        guard !t.fonts.isEmpty, let size = (s["fontSize"] as? NSNumber)?.doubleValue else { return nil }
        let lh = (s["lineHeight"] as? NSNumber)?.doubleValue
        let family = s["fontFamily"] as? String
        var value = fmt(size)
        if let lh { value += "/" + fmt(lh) }
        if let family { value += " " + family }
        let exact = t.fonts.filter { f in
            f.fontSize == size && (lh == nil || f.lineHeight == lh) && (family == nil || f.fontFamily == nil || f.fontFamily == family)
        }
        if !exact.isEmpty {
            return TokenMatch(prop: "typography", value: value, status: .token, tokens: exact.prefix(3).map { "'\($0.variant)'" }, nearest: nil, swatch: nil)
        }
        let sameSize = t.fonts.filter { $0.fontSize == size }
        let near = (sameSize.isEmpty ? t.fonts : sameSize).min { abs(($0.fontSize ?? 0) - size) < abs(($1.fontSize ?? 0) - size) }
        return TokenMatch(prop: "typography", value: value, status: .off, tokens: [],
                          nearest: near.map { "'\($0.variant)' (\(fmt($0.fontSize ?? 0))/\(fmt($0.lineHeight ?? 0)) \($0.fontFamily ?? ""))" }, swatch: nil)
    }

    static func isBool(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }

    static func fmt(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(format: "%g", d) }

    static func describe(_ v: Any?) -> String {
        guard let v else { return "null" }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return isBool(n) ? (n.boolValue ? "true" : "false") : fmt(n.doubleValue) }
        if JSONSerialization.isValidJSONObject(v), let d = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .withoutEscapingSlashes]) {
            return String(decoding: d, as: UTF8.self)
        }
        return "\(v)"
    }
}

import Foundation

/// JavaScript that snapshots the current screen's component layout.
///
/// - Component identity comes from Metro's dev module registry (`__r.getModules()`): every initialized module's
///   exports are indexed by object identity, so a fiber's `type` maps to its exact source module. Library
///   components (configured via the catalog JSON or Settings) get their public export name + generation (v1 `src/index.js`,
///   v2 `src/v2.js`); app components get their source file.
/// - Layout comes from Fabric's synchronous `nativeFabricUIManager.getBoundingClientRect`.
/// - Unfocused navigation screens are skipped, and boxes outside the window are dropped.
enum LayoutScript {
    static func snapshot(libraries: [String], includeApp: Bool) -> String {
        let libs = (try? JSONSerialization.data(withJSONObject: libraries)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        return "(" + body + ")(\(libs), \(includeApp ? "true" : "false"))"
    }

    static func details(id: Int) -> String { "(globalThis.__rnInspectorLayoutInfo ? globalThis.__rnInspectorLayoutInfo(\(id)) : null)" }

    private static let body = #"""
    function (LIBS, INCLUDE_APP) {
      var g = globalThis, hook = g.__REACT_DEVTOOLS_GLOBAL_HOOK__, UI = g.nativeFabricUIManager, R = g.__r;
      if (!hook || !hook.renderers) return { error: 'React DevTools hook not available' };
      if (!UI || typeof UI.getBoundingClientRect !== 'function') return { error: 'Layout capture needs the new architecture (Fabric)' };
      var L = g.__rnInspectorLayout || (g.__rnInspectorLayout = { map: null, modCount: -1, fibers: [] });
      var t0 = Date.now();

      function typeName(t) {
        if (!t) return null;
        if (typeof t === 'string') return t;
        return t.displayName || t.name || (t.render && (t.render.displayName || t.render.name)) || (t.type && t.type !== t && typeName(t.type)) || null;
      }
      function libOf(path) { for (var i = 0; i < LIBS.length; i++) if (path.indexOf(LIBS[i]) >= 0) return LIBS[i]; return null; }
      function isComponent(v) { return !!v && (typeof v === 'function' || (typeof v === 'object' && !!v.$$typeof)); }

      function buildMap() {
        var mods = R && R.getModules ? R.getModules() : null;
        if (!mods) return null;
        var list = [];
        if (typeof Map !== 'undefined' && mods instanceof Map) mods.forEach(function (m) { list.push(m); });
        else for (var k in mods) list.push(mods[k]);
        var init = 0;
        for (var i = 0; i < list.length; i++) if (list[i] && list[i].isInitialized) init++;
        if (L.map && init === L.modCount) return L.map;
        var map = new Map();
        list.forEach(function (m) {
          if (!m || !m.isInitialized || !m.verboseName || !m.publicModule) return;
          var vn = m.verboseName, ex = m.publicModule.exports;
          if (vn.indexOf('node_modules') >= 0 && !libOf(vn)) return;
          if (!ex || (typeof ex !== 'object' && typeof ex !== 'function')) return;
          if (isComponent(ex) && !map.has(ex)) map.set(ex, { path: vn, name: null });
          try {
            Object.keys(ex).forEach(function (k) {
              var v = ex[k];
              if ((k === 'default' || /^[A-Z]/.test(k)) && isComponent(v) && !map.has(v)) map.set(v, { path: vn, name: k === 'default' ? null : k });
            });
          } catch (e) {}
        });
        // Public entry points win: they give the name developers import + the generation.
        list.forEach(function (m) {
          if (!m || !m.isInitialized || !m.verboseName || !m.publicModule) return;
          var lib = libOf(m.verboseName);
          if (!lib) return;
          var rest = m.verboseName.slice(m.verboseName.indexOf(lib) + lib.length);
          var gen = /\/src\/index\.js$/.test(rest) || rest === '/index.js' ? 'v1' : /\/src\/v2\.js$/.test(rest) ? 'v2' : null;
          if (!gen) return;
          var ex = m.publicModule.exports;
          Object.keys(ex).forEach(function (k) {
            var v = ex[k];
            if (!/^[A-Z]/.test(k) || !isComponent(v)) return;
            var info = map.get(v) || { path: m.verboseName };
            info.publicName = k; info.gen = gen;
            map.set(v, info);
            try {
              Object.keys(v).forEach(function (sk) {
                var sv = v[sk];
                if (!/^[A-Z]/.test(sk) || !isComponent(sv)) return;
                var si = map.get(sv) || { path: m.verboseName };
                if (!si.publicName) { si.publicName = k + '.' + sk; si.gen = gen; map.set(sv, si); }
              });
            } catch (e) {}
          });
        });
        L.map = map; L.modCount = init;
        return map;
      }

      var map = buildMap();
      if (!map) return { error: 'Metro module registry not available (needs a dev build)' };

      function classify(f) {
        var info = (f.elementType && map.get(f.elementType)) || (f.type && map.get(f.type));
        if (!info) return null;
        var lib = libOf(info.path);
        if (lib) {
          return { kind: 'lib', name: info.publicName || typeName(f.type) || info.name || '?', pub: !!info.publicName,
                   gen: info.gen || (info.path.indexOf('/components-v2/') >= 0 ? 'v2' : 'v1'), path: info.path.slice(info.path.indexOf(lib)) };
        }
        if (!INCLUDE_APP) return null;
        return { kind: 'app', name: typeName(f.type) || info.name || '?', path: info.path.replace(/^(\.\.\/)+/, '') };
      }

      function rectOf(f) {
        try {
          var sn = f.stateNode;
          if (!sn || !sn.node) return null;
          var b = UI.getBoundingClientRect(sn.node, true);
          return b && b[2] > 0 && b[3] > 0 ? [b[0], b[1], b[2], b[3]] : null;
        } catch (e) { return null; }
      }
      function union(a, b) {
        if (!a) return b; if (!b) return a;
        var x = Math.min(a[0], b[0]), y = Math.min(a[1], b[1]);
        return [x, y, Math.max(a[0] + a[2], b[0] + b[2]) - x, Math.max(a[1] + a[3], b[1] + b[3]) - y];
      }
      function unfocused(f) {
        var p = f.memoizedProps;
        if (f.tag !== 5 && p && p.route && p.navigation && typeof p.navigation.isFocused === 'function') {
          try { return !p.navigation.isFocused(); } catch (e) {}
        }
        return false;
      }
      function describe(v, d) {
        if (v === null) return null;
        if (v === undefined) return '[undefined]';
        var t = typeof v;
        if (t === 'string') return v.length > 300 ? v.slice(0, 300) + '…' : v;
        if (t === 'number' || t === 'boolean') return v;
        if (t === 'function') return '[fn ' + (v.name || 'anonymous') + ']';
        if (v.$$typeof) return '<' + (typeName(v.type) || 'Element') + ' />';
        if (Array.isArray(v)) return d > 2 ? '[Array(' + v.length + ')]' : v.slice(0, 10).map(function (x) { return describe(x, d + 1); });
        if (t === 'object') {
          if (d > 2) return '{…}';
          var o = {}, i = 0;
          for (var k in v) { if (i++ >= 16) { o['…'] = '(' + Object.keys(v).length + ' keys)'; break; } o[k] = describe(v[k], d + 1); }
          return o;
        }
        return String(v);
      }
      function summarize(p, depth) {
        if (!p) return {};
        var o = {};
        for (var k in p) o[k] = describe(p[k], depth || 0);
        return o;
      }
      function textOf(f, budget) {
        var out = '';
        (function walk(n) {
          while (n && out.length < budget) {
            if (n.tag === 6 && typeof n.memoizedProps === 'string') out += (out ? ' ' : '') + n.memoizedProps;
            if (n.child) walk(n.child);
            n = n.sibling;
          }
        })(f.child);
        return out.length > budget ? out.slice(0, budget) + '…' : out;
      }

      var win = null, count = 0, LIMIT = 1500, seq = 0;
      L.fibers = [];
      function visible(r) {
        if (!win) return true;
        return r[0] < win[0] && r[1] < win[1] && r[0] + r[2] > 0 && r[1] + r[3] > 0 && r[2] * r[3] > 2;
      }
      function round(r) { return [Math.round(r[0] * 10) / 10, Math.round(r[1] * 10) / 10, Math.round(r[2] * 10) / 10, Math.round(r[3] * 10) / 10]; }

      function visit(f, out) {
        if (unfocused(f)) return null;
        var tag = f.tag;
        var cls = (tag === 0 || tag === 1 || tag === 11 || tag === 14 || tag === 15) ? classify(f) : null;
        var box = null, target = out;
        if (cls && count < LIMIT) {
          box = { id: seq++, kind: cls.kind, name: cls.name, gen: cls.gen || null, pub: !!cls.pub, path: cls.path, children: [] };
          target = box.children;
          L.fibers[box.id] = f;
        }
        var rect = tag === 5 ? rectOf(f) : null;
        for (var c = f.child; c; c = c.sibling) rect = union(rect, visit(c, target));
        if (box) {
          if (rect && visible(rect)) {
            count++;
            box.rect = round(rect);
            box.props = summarize(f.memoizedProps, 1);
            if (box.kind === 'lib') box.text = textOf(f, 160);
            out.push(box);
          } else if (box.children.length) {
            Array.prototype.push.apply(out, box.children);
          }
        }
        return rect;
      }

      var nodes = [];
      hook.renderers.forEach(function (_, rid) {
        (hook.getFiberRoots ? hook.getFiberRoots(rid) : []).forEach(function (root) {
          if (!win) {
            var h = root.current;
            while (h && h.tag !== 5) h = h.child;
            var wr = h && rectOf(h);
            if (wr && wr[2] > 100) win = [wr[2], wr[3]];
          }
          visit(root.current, nodes);
        });
      });

      var cur = g.__rnInspector && g.__rnInspector.current;
      return { window: win, screen: cur ? cur.name : null, nodes: nodes, count: count, truncated: count >= LIMIT, ms: Date.now() - t0 };
    }
    """#
}

/// Detail lookup installed alongside the snapshot (full props, owner, JSX creation stack).
extension LayoutScript {
    static let installDetails = #"""
    (function () {
      var g = globalThis;
      g.__rnInspectorLayoutInfo = function (id) {
        var L = g.__rnInspectorLayout, f = L && L.fibers[id];
        if (!f) return null;
        function typeName(t) { if (!t) return null; if (typeof t === 'string') return t; return t.displayName || t.name || (t.render && (t.render.displayName || t.render.name)) || null; }
        function describe(v, d) {
          if (v === null) return null; if (v === undefined) return '[undefined]';
          var t = typeof v;
          if (t === 'string') return v.length > 2000 ? v.slice(0, 2000) + '…' : v;
          if (t === 'number' || t === 'boolean') return v;
          if (t === 'function') return '[fn ' + (v.name || 'anonymous') + ']';
          if (v.$$typeof) return '<' + (typeName(v.type) || 'Element') + ' />';
          if (Array.isArray(v)) return d > 4 ? '[Array(' + v.length + ')]' : v.slice(0, 30).map(function (x) { return describe(x, d + 1); });
          if (t === 'object') { if (d > 4) return '{…}'; var o = {}; for (var k in v) o[k] = describe(v[k], d + 1); return o; }
          return String(v);
        }
        var owners = [], o = f._debugOwner;
        while (o && owners.length < 8) { var n = typeName(o.type); if (n) owners.push(n); o = o._debugOwner; }
        var stack = f._debugStack && f._debugStack.stack ? String(f._debugStack.stack) : null;

        // Resolved styles: the component's outermost host view, plus its first text node for typography.
        function flat(s, out, d) {
          if (!s || d > 12) return out;
          if (Array.isArray(s)) { for (var i = 0; i < s.length; i++) flat(s[i], out, d + 1); return out; }
          if (typeof s !== 'object') return out;
          for (var k in s) {
            var v = s[k];
            if (v && typeof v === 'object' && typeof v.__getValue === 'function') { try { v = v.__getValue(); } catch (e) {} }
            if (v !== undefined) out[k] = v;
          }
          return out;
        }
        function firstHost(n, pred) {
          var stackN = n ? [n] : [];
          while (stackN.length) {
            var x = stackN.shift();
            if (x.tag === 5 && pred(x)) return x;
            for (var c = x.child; c; c = c.sibling) stackN.push(c);
          }
          return null;
        }
        function isText(x) { return x.type === 'RCTText' || x.type === 'RCTVirtualText'; }
        var host = f.tag === 5 ? f : firstHost(f.child, function () { return true; });
        var text = host && isText(host) ? host : firstHost(f.child, isText);
        function styleOf(h) { return h ? { type: String(h.type), style: describe(flat(h.memoizedProps && h.memoizedProps.style, {}, 0), 0) } : null; }
        var styles = { view: styleOf(host), text: text && text !== host ? styleOf(text) : null,
                       prop: describe(flat(f.memoizedProps && f.memoizedProps.style, {}, 0), 0) };
        return { props: describe(f.memoizedProps, 0), owners: owners, stack: stack, styles: styles };
      };
      return true;
    })()
    """#
}

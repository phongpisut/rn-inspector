import Foundation

/// Element inspect mode: tap an element in the running app to select it in the Layout tab.
///
/// While inspect mode is on, the root host view of every React root gets responder-capture handlers patched into
/// its current Fabric props (`stateNode.canonical.currentProps`, the object the responder system reads). The root
/// wins every touch in the capture phase, so the tap never reaches buttons underneath. The touched fiber is stored
/// and its coordinates are pushed through the `__rnInspectorPicked` CDP binding. Props are re-patched after each
/// commit, because React replaces `currentProps` when the root re-renders. Nothing is patched in `memoizedProps`,
/// so React's diffing is untouched. Turning the mode off restores the original props objects.
enum InspectScript {
    static let bindingName = "__rnInspectorPicked"

    static func setMode(_ on: Bool) -> String { "(" + body + ")(\(on ? "true" : "false"))" }

    private static let body = #"""
    function (ON) {
      var g = globalThis, hook = g.__REACT_DEVTOOLS_GLOBAL_HOOK__;
      if (!hook || !hook.renderers) return { error: 'React DevTools hook not available' };
      var I = g.__rnInspectorPickState || (g.__rnInspectorPickState = { on: false, hooked: false, last: null, patched: [] });
      I.on = !!ON;

      // The should-set event targets the touched element; the grant event targets the root, so remember it here.
      var touched = null;
      function grab(e) { if (I.on) touched = (e && e._targetInst) || null; return I.on; }
      function no() { return false; }
      function onGrant(e) {
        var ne = (e && e.nativeEvent) || {};
        I.last = { fiber: touched, x: ne.pageX, y: ne.pageY, t: Date.now() };
        touched = null;
        var send = g.__rnInspectorPicked;
        if (typeof send === 'function') {
          try { send(JSON.stringify({ x: ne.pageX, y: ne.pageY, t: I.last.t })); } catch (err) {}
        }
      }
      var HANDLERS = {
        onStartShouldSetResponderCapture: grab,
        onMoveShouldSetResponderCapture: grab,
        onResponderGrant: onGrant,
        onResponderTerminationRequest: no,
      };

      function rootHosts() {
        var out = [];
        hook.renderers.forEach(function (_, rid) {
          (hook.getFiberRoots ? hook.getFiberRoots(rid) : []).forEach(function (root) {
            var h = root.current;
            while (h && h.tag !== 5) h = h.child;
            if (h && h.stateNode && h.stateNode.canonical) out.push(h.stateNode.canonical);
          });
        });
        return out;
      }
      function patch(c) {
        var cur = c.currentProps;
        if (!cur || cur.__rnInspectorOriginal) return;
        var p = {};
        for (var k in cur) p[k] = cur[k];
        for (var h in HANDLERS) p[h] = HANDLERS[h];
        Object.defineProperty(p, '__rnInspectorOriginal', { value: cur, enumerable: false });
        c.currentProps = p;
        if (I.patched.indexOf(c) < 0) I.patched.push(c);
      }
      function unpatch(c) {
        var cur = c.currentProps;
        if (cur && cur.__rnInspectorOriginal) c.currentProps = cur.__rnInspectorOriginal;
      }
      function apply() {
        if (I.on) rootHosts().forEach(patch);
        else { I.patched.forEach(unpatch); I.patched = []; }
      }

      if (!I.hooked) {
        I.hooked = true;
        var original = hook.onCommitFiberRoot;
        hook.onCommitFiberRoot = function () {
          var r = original ? original.apply(this, arguments) : undefined;
          if (I.on) { try { apply(); } catch (e) {} }
          return r;
        };
      }
      apply();
      return { on: I.on, roots: I.patched.length };
    }
    """#

    /// Box ids from the last layout snapshot that contain the tapped element, nearest first.
    static let pickChain = #"""
    (function () {
      var g = globalThis, I = g.__rnInspectorPickState, L = g.__rnInspectorLayout;
      if (!I || !I.last) return null;
      var ids = [];
      if (L && L.fibers && I.last.fiber) {
        var index = new Map();
        L.fibers.forEach(function (f, id) { if (f) { index.set(f, id); if (f.alternate) index.set(f.alternate, id); } });
        for (var f = I.last.fiber; f; f = f.return) {
          if (index.has(f)) ids.push(index.get(f));
          else if (f.alternate && index.has(f.alternate)) ids.push(index.get(f.alternate));
        }
      }
      return { ids: ids, x: I.last.x, y: I.last.y };
    })()
    """#
}

/// Reads the design tokens the app actually ships: v2 `spacing` / `radius` / `componentSize` / `FONT_VARIANT`,
/// v1 `Theme.FontStyles` and `Theme.Colors`, and the active theme (from the ThemeContext provider value).
enum TokenScript {
    static func read(libraries: [String]) -> String {
        let libs = (try? JSONSerialization.data(withJSONObject: libraries)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        return "(" + body + ")(\(libs))"
    }

    private static let body = #"""
    function (LIBS) {
      var g = globalThis, R = g.__r, hook = g.__REACT_DEVTOOLS_GLOBAL_HOOK__;
      var mods = R && R.getModules ? R.getModules() : null;
      if (!mods) return { error: 'Metro module registry not available' };
      var list = [];
      if (typeof Map !== 'undefined' && mods instanceof Map) mods.forEach(function (m) { list.push(m); });
      else for (var k in mods) list.push(mods[k]);
      var v1 = null, v2 = null;
      list.forEach(function (m) {
        if (!m || !m.isInitialized || !m.verboseName || !m.publicModule) return;
        var vn = m.verboseName;
        for (var i = 0; i < LIBS.length; i++) {
          var at = vn.indexOf(LIBS[i]);
          if (at < 0) continue;
          var rest = vn.slice(at + LIBS[i].length);
          if (/\/src\/v2\.js$/.test(rest)) v2 = v2 || m.publicModule.exports;
          else if (/\/src\/index\.js$/.test(rest) || rest === '/index.js') v1 = v1 || m.publicModule.exports;
        }
      });

      function plain(o, d) {
        if (o == null || d > 4) return null;
        if (typeof o === 'number' || typeof o === 'string') return o;
        if (typeof o !== 'object') return null;
        var out = {};
        for (var k in o) { var v = plain(o[k], d + 1); if (v !== null) out[k] = v; }
        return out;
      }
      function isColor(s) { return typeof s === 'string' && /^(#[0-9a-f]{3,8}|rgba?\(|hsla?\(|transparent$)/i.test(s.trim()); }

      var palette = {};
      var Theme = v1 && v1.Theme;
      var Colors = (Theme && Theme.Colors) || (v1 && v1.Colors);
      if (Colors) {
        Object.getOwnPropertyNames(Colors).forEach(function (name) {
          var c; try { c = Colors[name]; } catch (e) { return; }
          if (!c || typeof c !== 'object') return;
          var sw; try { sw = c.swatches; } catch (e) {}
          if (sw && typeof sw === 'object') {
            Object.keys(sw).forEach(function (s) { if (isColor(sw[s])) palette['Colors.' + name + '.shade(' + s + ')'] = sw[s]; });
          }
          var p; try { p = c.primary; } catch (e) {}
          if (isColor(p)) palette['Colors.' + name + '.primary'] = p;
        });
      }

      // Active theme: the ThemeContext provider value ({ theme, mode, toggleTheme }).
      var active = null, mode = null;
      try {
        hook.renderers.forEach(function (_, rid) {
          (hook.getFiberRoots ? hook.getFiberRoots(rid) : []).forEach(function (root) {
            (function walk(f, depth) {
              while (f && !active) {
                var v = f.tag === 10 && f.memoizedProps ? f.memoizedProps.value : null;
                if (v && typeof v === 'object' && v.theme && typeof v.toggleTheme === 'function') { active = v.theme; mode = v.mode || null; return; }
                if (depth < 60 && f.child) walk(f.child, depth + 1);
                f = f.sibling;
              }
            })(root.current, 0);
          });
        });
      } catch (e) {}
      if (!active && Theme) active = Theme.LightTheme || null;

      var themeColors = {}, n = 0;
      (function flatten(o, path, d) {
        if (!o || typeof o !== 'object' || d > 6 || n > 6000) return;
        for (var k in o) {
          var v; try { v = o[k]; } catch (e) { continue; }
          var p = path + (/^[A-Za-z_$][\w$]*$/.test(k) ? '.' + k : "['" + k + "']");
          if (isColor(v)) { themeColors[p] = v; n++; }
          else if (v && typeof v === 'object') flatten(v, p, d + 1);
        }
      })(active, 'theme', 0);

      return {
        found: { v1: !!v1, v2: !!v2 },
        mode: mode,
        spacing: v2 ? plain(v2.spacing, 0) : null,
        radius: v2 ? plain(v2.radius, 0) : null,
        componentSize: v2 ? plain(v2.componentSize, 0) : null,
        fontVariant: v2 ? plain(v2.FONT_VARIANT, 0) : null,
        fontStyles: Theme ? plain(Theme.FontStyles, 0) : null,
        palette: palette,
        theme: themeColors,
      };
    }
    """#
}

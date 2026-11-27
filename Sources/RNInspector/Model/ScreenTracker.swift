import Foundation

/// JavaScript injected into the app through `Runtime.evaluate`.
/// It wraps React DevTools' `onCommitFiberRoot` hook, finds the focused React Navigation route after each commit,
/// and pushes changes through the `__rnInspectorNav` CDP binding. It is idempotent: evaluating it again just
/// returns the current screen, so it doubles as the polling fallback and reinstalls itself after a reload.
enum ScreenTracker {
    static let bindingName = "__rnInspectorNav"

    static let script = #"""
    (function () {
      var g = globalThis;
      var S = g.__rnInspector || (g.__rnInspector = { lastKey: null, current: null, navRef: null, hooked: false });
      var hook = g.__REACT_DEVTOOLS_GLOBAL_HOOK__;
      // Version 2 adds route params. Re-attach listeners and the commit hook so they use the new functions.
      if (S.v !== 2) { S.v = 2; S.navRef = null; S.hooked = false; S.lastParams = undefined; }

      // Route params as a JSON string: functions, cycles and deep or huge values are made safe (capped at 20 KB).
      function paramsOf(route) {
        if (!route || route.params == null) return null;
        var seen = [];
        function safe(v, d) {
          if (v === null || typeof v === 'number' || typeof v === 'boolean' || typeof v === 'string') return v;
          if (v === undefined) return '[undefined]';
          if (typeof v === 'function') return '[Function ' + (v.name || 'anonymous') + ']';
          if (typeof v !== 'object') return String(v);
          if (v instanceof Date) return v.toISOString();
          if (seen.indexOf(v) >= 0) return '[Circular]';
          if (d > 6) return Array.isArray(v) ? '[Array(' + v.length + ')]' : '[Object]';
          seen.push(v);
          var out;
          if (Array.isArray(v)) { out = v.slice(0, 100).map(function (x) { return safe(x, d + 1); }); if (v.length > 100) out.push('… ' + (v.length - 100) + ' more'); }
          else { out = {}; Object.keys(v).slice(0, 200).forEach(function (k) { try { out[k] = safe(v[k], d + 1); } catch (e) { out[k] = '[Error]'; } }); }
          seen.pop();
          return out;
        }
        try {
          var s = JSON.stringify(safe(route.params, 0));
          return s.length > 20000 ? s.slice(0, 20000) + '…(truncated)' : s;
        } catch (e) { return null; }
      }

      function eachFiber(fn) {
        if (!hook || !hook.renderers) return;
        hook.renderers.forEach(function (_, rid) {
          var roots = hook.getFiberRoots ? hook.getFiberRoots(rid) : null;
          if (!roots) return;
          roots.forEach(function (root) {
            (function walk(f, d) {
              while (f) {
                if (fn(f, d) === true) return true;
                if (f.child && walk(f.child, d + 1)) return true;
                f = f.sibling;
              }
            })(root.current, 0);
          });
        });
      }

      // The NavigationContainer ref (navigationRef) gives the exact focused route, synchronously.
      function findNavRef() {
        var found = null;
        eachFiber(function (f) {
          var r = f.ref && typeof f.ref === 'object' ? f.ref.current : null;
          if (r && typeof r.getRootState === 'function' && typeof r.addListener === 'function') { found = r; return true; }
        });
        return found;
      }

      function fromNavRef(ref) {
        var st = ref.getRootState();
        var path = [], route = null;
        while (st && st.routes && st.routes.length) {
          route = st.routes[st.index == null ? 0 : st.index];
          path.push(route.name);
          st = route.state;
        }
        return route ? { name: route.name, key: route.key || route.name, path: path, params: paramsOf(route) } : null;
      }

      // Fallback when no container ref is reachable: deepest focused screen in the fiber tree.
      function fromFibers() {
        var chain = [];
        eachFiber(function (f, depth) {
          var p = f.memoizedProps;
          if (p && p.route && p.route.name && p.navigation && typeof p.navigation.isFocused === 'function') {
            try { if (p.navigation.isFocused()) chain.push({ name: p.route.name, key: p.route.key, depth: depth, params: paramsOf(p.route) }); } catch (e) {}
          }
        });
        if (!chain.length) return null;
        chain.sort(function (a, b) { return a.depth - b.depth; });
        var seen = {}, path = [];
        chain.forEach(function (c) { if (!seen[c.key]) { seen[c.key] = 1; path.push(c.name); } });
        var leaf = chain[chain.length - 1];
        return { name: leaf.name, key: leaf.key, path: path, params: leaf.params };
      }

      function compute() {
        if (S.navRef) { try { var c = fromNavRef(S.navRef); if (c) return c; } catch (e) {} }
        return fromFibers();
      }

      function mark(cur, source) {
        if (!cur || !cur.key) return;
        var params = cur.params == null ? null : cur.params;
        if (cur.key === S.lastKey && params === S.lastParams) return;
        cur.update = cur.key === S.lastKey; // same screen, params changed (setParams)
        S.lastKey = cur.key;
        S.lastParams = params;
        cur.t = Date.now();
        cur.src = source;
        S.current = cur;
        if (typeof g.__rnInspectorNav === 'function') {
          try { g.__rnInspectorNav(JSON.stringify(cur)); } catch (e) {}
        }
      }

      function attach(ref) {
        S.navRef = ref;
        if (!ref) return;
        try {
          ref.addListener('state', function () {
            if (S.navRef !== ref) return;
            try { mark(fromNavRef(ref), 'state'); } catch (e) {}
          });
        } catch (e) {}
      }

      // Called by the XHR hook at send time: the focused route at the exact moment the request starts.
      g.__rnInspectorTag = function () {
        var cur = null;
        try { cur = S.navRef ? fromNavRef(S.navRef) : null; } catch (e) {}
        if (cur) mark(cur, 'request');
        return S.current;
      };

      var ref = findNavRef();
      if (ref !== S.navRef) attach(ref);

      if (!S.hooked && hook) {
        S.hooked = true;
        var original = hook.onCommitFiberRoot, timer = null;
        hook.onCommitFiberRoot = function () {
          var r = original ? original.apply(this, arguments) : undefined;
          if (!timer) timer = setTimeout(function () {
            timer = null;
            if (!S.navRef) attach(findNavRef());
            try { mark(compute(), 'commit'); } catch (e) {}
          }, 60);
          return r;
        };
      }

      try { mark(compute(), 'poll'); } catch (e) {}
      return S.current ? { name: S.current.name, key: S.current.key, path: S.current.path, params: S.current.params, t: S.current.t, viaRef: !!S.navRef } : null;
    })()
    """#

    /// Captures response bodies on the JS side by wrapping XMLHttpRequest (fetch and axios both use it in RN).
    /// We avoid CDP `Network.getResponseBody`: RN 0.87 stores bodies via `RCTStringViewFromNSString`, which uses the
    /// UTF-16 length for UTF-8 bytes, so non-ASCII (e.g. Thai) bodies get cut mid-character and the app aborts on
    /// "string_view contains invalid UTF-8 bytes" when the body is sent to the debugger.
    static let bodyHook = #"""
    (function () {
      var g = globalThis;
      var VERSION = 2;
      if (g.__rnInspectorBodiesInstalled === VERSION) return true;
      var X = g.XMLHttpRequest;
      if (!X || !X.prototype) return false;
      // Always wrap the original methods so upgrading the hook never double-wraps.
      var orig = g.__rnInspectorXHROrig || (g.__rnInspectorXHROrig = { open: X.prototype.open, send: X.prototype.send });
      g.__rnInspectorBodiesInstalled = VERSION;
      var queue = [], LIMIT = 2000000;
      function push(e) {
        if (typeof e.body === 'string' && e.body.length > LIMIT) { e.body = e.body.slice(0, LIMIT); e.truncated = true; }
        queue.push(e);
        if (queue.length > 300) queue.shift();
      }
      var open = orig.open, send = orig.send;
      X.prototype.open = function (method, url) {
        this.__rni = { method: String(method || 'GET').toUpperCase(), url: String(url) };
        return open.apply(this, arguments);
      };
      X.prototype.send = function () {
        var xhr = this, info = xhr.__rni;
        if (info && !xhr.__rniHooked) {
          xhr.__rniHooked = true;
          info.t = Date.now();
          var tag = typeof g.__rnInspectorTag === 'function' ? g.__rnInspectorTag() : null;
          var stack = '';
          try { stack = String(new Error().stack || ''); } catch (e) {}
          push({ kind: 'start', method: info.method, url: info.url, t: info.t,
                 screenKey: tag ? tag.key : null, screenName: tag ? tag.name : null,
                 stack: stack.length > 6000 ? stack.slice(0, 6000) : stack });
          xhr.addEventListener('loadend', function () {
            var e = { kind: 'body', method: info.method, url: xhr.responseURL || info.url, origUrl: info.url, status: xhr.status, t: info.t };
            try {
              var rt = xhr.responseType;
              if (rt === '' || rt === 'text') { e.body = xhr.responseText; push(e); }
              else if (rt === 'json') { e.body = JSON.stringify(xhr.response); push(e); }
              else if (rt === 'blob' && xhr.response && typeof FileReader !== 'undefined') {
                var fr = new FileReader();
                fr.onload = function () { e.body = String(fr.result); push(e); };
                fr.onerror = function () { e.note = 'Could not read blob body'; push(e); };
                fr.readAsText(xhr.response);
              } else { e.note = 'Body of type "' + rt + '" not captured'; push(e); }
            } catch (err) { e.note = 'Body capture failed: ' + err; push(e); }
          });
        }
        return send.apply(this, arguments);
      };
      g.__rnInspectorDrainBodies = function () { var q = queue; queue = []; return q; };
      return true;
    })()
    """#

    static let drainBodies = "(globalThis.__rnInspectorDrainBodies ? globalThis.__rnInspectorDrainBodies() : [])"

    /// Serializes a console argument object so `console.log({...})` shows real content instead of "Object".
    static let serializeObject = #"""
    function () {
      try {
        if (this instanceof Error) return this.stack || String(this);
        var seen = new WeakSet();
        var s = JSON.stringify(this, function (k, v) {
          if (typeof v === 'object' && v !== null) { if (seen.has(v)) return '[Circular]'; seen.add(v); }
          if (typeof v === 'function') return '[Function ' + (v.name || 'anonymous') + ']';
          if (typeof v === 'bigint') return v.toString() + 'n';
          return v;
        }, 2);
        if (s === undefined) return String(this);
        return s.length > 30000 ? s.slice(0, 30000) + '\n… (truncated)' : s;
      } catch (e) { return String(this); }
    }
    """#
}

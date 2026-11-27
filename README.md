# RN Inspector

![RN Inspector](docs/screenshot.png)

Native macOS (SwiftUI) inspector for React Native apps running under Metro. It connects to Metro's inspector proxy (Chrome DevTools Protocol), so it needs no changes to the app.

```bash
./build-app.sh --open        # builds "build/RN Inspector.app" and launches it
swift run                    # or run directly during development
./make-dmg.sh                # drag-to-Applications installer: build/RNInspector-<version>.dmg
```

The app icon is `assets/AppIcon.svg`. The build renders it to `AppIcon.icns`, so edit the SVG and rebuild.

Requires macOS 15+, Metro running, and React Native 0.76 or later (the Network domain). Claude features use your local `claude` CLI.

## Tabs
- **Console**: console.* output and exceptions. Objects are serialized to real JSON instead of showing "Object". Filter by level, search, multi-select with ⌘C, and a detail pane (⌘F to find).
- **Network**: requests with status, timing and a duration bar. The detail view has headers, pretty bodies, a timing breakdown, and one-click copy as URL, cURL, Request, Response, Markdown or JSON.
- **Journey**: each screen you visit (React Navigation route path), the APIs it called, an offset waterfall, total, average and slowest timings, and time on screen.

- **Layout**: wireframe of the current screen built from the live component tree, with exact on-screen frames.
  - Each box is a real component: green = common-components **v2**, yellow = **v1**, blue = app component (with its source file), grey = library internals.
  - Click a box (or tree row) for the catalog entry: import line, documented props vs. live values (required or deprecated flags), v1 → v2 migration hint, docs link, "Rendered by" chain, and **Open source** at the JSX line that created it.
  - Use Capture (⌘R) or Live mode. It captures automatically on screen change while the tab is open.
  - **Inspect** (⌘I) turns on element inspect mode: tap any element in the running app and it's selected here. Taps are captured at the app's root view while the mode is on, so buttons don't fire. Turn it off with ⌘I or **Done**.
  - **Style → tokens** maps the selected component's resolved style (outer host view + first text node) and its measured frame to design tokens read live from the app: colors → active `theme.*` path / `Colors.<name>.shade(n)`, padding/margin/gap → `spacing.*`, border radius → `radius[...]`, width/height → `componentSize.*`, fontSize/lineHeight/fontFamily → v2 Text variant. Values that match no token are flagged off-token with the nearest one. Right-click a row to copy the token. The mapping is included in **Copy info** and **Ask Claude**.

### Component catalog (private, not bundled)
The component mapping/docs live in a JSON file that is **not** shipped in the app or the repo (`catalog/*.json` is git-ignored;
see `catalog/example.json` for the schema). Nothing is bundled or loaded by default. Click the **gear (top right) → Layout → Load JSON…** (or **Load JSON…** in the Layout tab)
and pick your file. It's validated and only its path is remembered (the file isn't copied); **Unload** forgets it.
Keep your org's file somewhere private, e.g. `build/common-components.json` (git-ignored, never packaged into the app or DMG).

Without a catalog the Layout tab still works (identity mapping, v1/v2 badges), just without props/docs/migration hints.
Generate one for your org from the installed package's `.d.ts` files (needs a `cc` index tool; set its path with `--cc`):

```bash
node scripts/gen-catalog.mjs --out build/common-components.json --app <app dir> --package @scope/components --docs-base <docs url>
```

Share the resulting file only inside your org. For other apps or libraries, set **Settings → Layout → Component libraries**.

Requires the new architecture (Fabric) and a dev build.

## Claude panel
- Attach context (current screen journey, selected request, recent errors, logs) and ask questions.
- Claude runs in the Claude working directory (Settings, ⌘,) with read-only tools (Read, Grep, Glob), so it can look at your source.
- The ⟲ menu continues an existing Claude Code session for that directory as a **fork**, so the original session is untouched.

## How screen tracking works
On connect, the inspector evaluates a small script inside the app. It wraps the React DevTools commit hook, finds the focused navigation route after each render, and reports changes through a CDP binding. The script is reinstalled automatically after a reload.

Shortcuts: ⌘1–4 switch tabs · ⌘R captures layout · ⌘I inspect mode · ⌘K clears captured data · ⇧⌘E exports a JSONL capture.

## Releases
Push a tag and GitHub Actions builds the DMG and attaches it to a GitHub release (`.github/workflows/release.yml`):

```bash
git tag v1.0.0 && git push origin v1.0.0
```

You can also run **Actions → Release DMG → Run workflow** with a version. The build is ad-hoc signed (not notarized), so the first launch needs right-click → Open.

## Claude / credentials
The Claude panel runs your own local `claude` CLI; the app stores no tokens or API keys. Sign in once with **Settings → Claude → Sign in…**
(OAuth, `claude /login`) or use whatever login/API key your CLI already has. Set a profile dir to use a different account. Set the working directory to your project folder (no default is assumed).

## Credits
Created by Phongpisut (also shown in Settings → Credits).

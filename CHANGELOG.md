# Changelog

## 0.3.0

- Canvases publish as Claude artifacts in Claude Code cloud sessions, where the local server's URL is unreachable. `canvas artifact <file> --out <dir>` builds a page fragment and the compiled canvas beside a shared, cached runtime (`canvas-runtime.js`, `canvas-runtime.css`), and prints the Artifact tool parameters. The post-write hook reports that command instead of opening a browser, and the skill has the agent publish and republish. The artifact follows its viewer's light or dark setting, and a canvas that fails to load shows the error rather than a blank page.
- `canvas export` and `canvas artifact` report an option that is missing its value instead of hanging.
- The error panel mentions `.canvas-errors.log` only on the local server, which is the only host that writes it.
- `surface` config key / `CANVAS_SURFACE` (`browser` or `artifact`) overrides the default.
- On-demand install in Claude Code cloud sessions. Every cloud session starts in a fresh container, so the session-start install was paid by sessions that never drew a canvas. When `CLAUDE_CODE_REMOTE=true` the session-start hook now installs nothing and gives the agent the install command, which the skill has it run before its first canvas; the post-write hook remains the fallback. Local sessions are unchanged.
- `install` config key / `CANVAS_INSTALL` (`eager` or `lazy`) overrides the default for either harness.
- A cloud environment setup script can pre-install the runtime (`scripts/setup.sh --into ~/.local/share/agent-canvas/tool`); the hooks then find it and do nothing. See the README.

## 0.2.1

- Sharing reports the concrete URL. Cloudflare assigns a suffixed project host (e.g. `canvases-jane-17n.pages.dev`) when `<project>.pages.dev` is already taken by another account; the published and unpublished URLs are now read from wrangler's deploy output instead of being composed from the project name, and `canvas unpublish` accepts any `*.pages.dev` URL.

## 0.2.0

- Self-installing plugin. A session-start hook (`hooks/ensure-installed.sh`) installs the runtime into `~/.local/share/agent-canvas/tool` on first use and re-syncs it when the plugin version changes, so `claude plugin install` / `agent plugin marketplace add` is the whole install; no clone needed. The post-write hook bootstraps too, in case a first canvas lands before session start finishes. A developer checkout set up with `scripts/canvas setup` is left alone and takes precedence.
- `setup.sh --into <dir>` syncs a checkout into a target before installing there; falls back through `pnpm`, `corepack pnpm`, `npx pnpm`, `npm`.
- Tool-home resolution prefers candidates whose runtime is actually installed, so a bare plugin cache is never mistaken for the tool.

## 0.1.1

- Fix plugin-manager installs. Plugin managers copy the repository into a cache without installing the runtime, so hooks running from that copy failed with "runtime dependencies are missing". Scripts and hooks now resolve the installed tool (`CANVAS_HOME`) via the environment, the `home` key `canvas setup` records in `~/.config/agent-canvas/config.json`, or the `canvas` command on `PATH`, instead of assuming it is beside them.
- Skill no longer describes the tool as living "two levels above `SKILL.md`"; it points at `canvas config`'s `home`.
- `canvas config` labels `home` as the installed tool directory.

## 0.1.0

Initial release.

- Skill (`skills/agent-canvas`) adapted from Cursor's built-in canvas skill for terminal agents.
- Local runtime: Vite dev server rendering `.canvas.tsx` files through a vendored, Mantine-backed implementation of the `cursor/canvas` API, with live reload, short `/c/<workspace>/<name>` URLs and an index page.
- `canvas check`: `tsc` plus the skill's file rules; surfaced automatically after every write by a post-tool hook (Cursor CLI `postToolUse`, Claude Code `PostToolUse`), which also opens each canvas in the browser the first time it passes.
- `canvas export`: single-file HTML (fonts inlined), PNG and PDF.
- `canvas share` / `publish` / `unpublish` / `list`: Cloudflare Pages publishing with per-canvas aliases and immediate tombstone revocation.
- Theme presets: `cursor` (default) and `oxide`; configurable canvas root, port and Pages project via `~/.config/agent-canvas/config.json`.
- Plugin manifests for the Cursor CLI and Claude Code, plus `canvas install cursor|claude` for installs without the plugin system.

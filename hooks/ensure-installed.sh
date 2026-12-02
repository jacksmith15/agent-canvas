#!/usr/bin/env bash
# Make sure the tool is installed, installing or updating it from a plugin
# checkout when it is not.
#
# Usage: ensure-installed.sh [--session-start] [<plugin-root>]
#
# Called by the session-start hooks (with --session-start), by the agent when
# the skill's install step applies, and, as a fallback, by the post-write hook.
# Fast path (no output, exit 0): the config points at an installed tool that is
# either a developer checkout or a managed install already at this plugin's
# version. Otherwise the plugin checkout is synced into the managed location
# (~/.local/share/agent-canvas/tool) and its runtime installed, which takes a
# while the first time. Prints one status line when it did something.
#
# With --session-start, an install that is due is deferred when the install
# mode is "lazy" (see canvas_install_mode in lib.sh): nothing is installed, and
# the one line printed is the command that installs it, for the agent to run
# before its first canvas.
set -uo pipefail

# shellcheck source=../scripts/lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)/lib.sh"

session_start=0
if [ "${1:-}" = "--session-start" ]; then
  session_start=1
  shift
fi

plugin_root="${1:-$(cd "$(dirname "$(real_path "${BASH_SOURCE[0]}")")/.." && pwd)}"
plugin_root="$(cd "$plugin_root" && pwd)"
plugin_version="$(plugin_version_of "$plugin_root")"

home="$(config_get home)"
home="${home/#\~/$HOME}"
managed="$(config_get managed)"
installed_version="$(config_get version)"

if [ -n "$home" ] && is_tool_home "$home" && runtime_installed_at "$home"; then
  # A developer checkout is left alone; a managed install is refreshed only
  # when the plugin has moved on.
  if [ "$managed" != "true" ] || [ -z "$plugin_version" ] || [ "$installed_version" = "$plugin_version" ]; then
    exit 0
  fi
  action="updated to $plugin_version"
  pending="out of date (the plugin is at $plugin_version)"
else
  action="installed"
  pending="not installed"
fi

if [ "$session_start" -eq 1 ] && [ "$(canvas_install_mode)" = "lazy" ]; then
  echo "agent-canvas: runtime $pending; this environment installs it on demand. Before writing the first canvas, run: bash \"$plugin_root/hooks/ensure-installed.sh\" \"$plugin_root\" (20-90 s, needs Node and network)."
  exit 0
fi

# Serialise concurrent bootstraps (session start and a first write can race).
lock="$CANVAS_DATA_DIR/.install.lock"
mkdir -p "$CANVAS_DATA_DIR"
waited=0
until mkdir "$lock" 2>/dev/null; do
  sleep 1
  waited=$((waited + 1))
  if [ "$waited" -ge 180 ]; then
    echo "agent-canvas: another install has held $lock for 3 minutes; remove it if no install is running." >&2
    exit 1
  fi
done
trap 'rmdir "$lock" 2>/dev/null' EXIT

# Re-check after acquiring the lock: the other process may have finished.
home="$(config_get home)"
home="${home/#\~/$HOME}"
if [ -n "$home" ] && is_tool_home "$home" && runtime_installed_at "$home" && [ "$(config_get version)" = "$plugin_version" ]; then
  exit 0
fi

if ! "$plugin_root/scripts/setup.sh" --into "$CANVAS_MANAGED_HOME" --quiet; then
  echo "agent-canvas: runtime install failed. Run $plugin_root/scripts/setup.sh --into $CANVAS_MANAGED_HOME to see why." >&2
  exit 1
fi

if [ -x "$HOME/.local/bin/canvas" ]; then
  echo "agent-canvas: runtime $action at $CANVAS_MANAGED_HOME; the \`canvas\` command is ~/.local/bin/canvas ($CANVAS_MANAGED_HOME/scripts/canvas)."
else
  echo "agent-canvas: runtime $action at $CANVAS_MANAGED_HOME; the \`canvas\` command is $CANVAS_MANAGED_HOME/scripts/canvas."
fi

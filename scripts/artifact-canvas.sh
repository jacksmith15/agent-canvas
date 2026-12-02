#!/usr/bin/env bash
# Build a canvas as a Claude artifact: a small page plus the files it loads.
#
# Usage: artifact-canvas.sh <path/to/name.canvas.tsx> [options]
#
#   --out <dir>      Directory to write into. Default:
#                    <canvases dir>/artifacts/<name>. The Artifact tool only
#                    publishes files under the session's working directory or
#                    scratchpad, so pass a directory there.
#   --title <text>   The artifact's name, shown in the viewer's tab and gallery.
#                    Default: the file name with its words capitalised.
#   --no-fonts       Leave the self-hosted fonts out of the runtime.
#
# Writes four files into <dir>:
#   <name>.html          the page: a fragment, as the artifact host expects
#   <name>.canvas.js     the compiled canvas (small, unminified)
#   canvas-runtime.js    the shared runtime, identical for every canvas
#   canvas-runtime.css   its stylesheet
# and prints the Artifact tool parameters that publish them.
set -uo pipefail

# shellcheck source=lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

usage() {
  sed -n '2,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

canvas=""
out=""
title=""
fonts=1

while [ $# -gt 0 ]; do
  case "$1" in
    --out) out="${2:-}"; shift 2 ;;
    --title) title="${2:-}"; shift 2 ;;
    --no-fonts) fonts=0; shift ;;
    -h | --help) usage; exit 0 ;;
    -*) echo "artifact-canvas: unknown option $1" >&2; usage >&2; exit 64 ;;
    *) canvas="$1"; shift ;;
  esac
done

if [ -z "$canvas" ]; then
  usage >&2
  exit 64
fi

file="$(resolve_canvas_path "$canvas")" || exit 1
name="$(basename "$file" .canvas.tsx)"

ensure_node || { echo "artifact-canvas: node is not available." >&2; exit 1; }
ensure_runtime_installed || exit 1

[ -z "$out" ] && out="$(dirname "$file")/artifacts/$name"
case "$out" in
  /*) ;;
  *) out="$(pwd)/$out" ;;
esac
mkdir -p "$out" || exit 1
out="$(cd "$out" && pwd)"

build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT

vite_build() {
  (cd "$CANVAS_RUNTIME_DIR" && ./node_modules/.bin/vite build --config vite.artifact.config.ts) >"$build_dir/build.log" 2>&1
}

fail_build() {
  echo "artifact-canvas: $1 build failed:" >&2
  tail -n 30 "$build_dir/build.log" >&2
  exit 1
}

# The runtime does not depend on the canvas, only on the theme, the fonts
# switch and the runtime's own sources, so it is built once per combination
# and reused. The key covers the sources so a changed shim is never served stale.
sources_sum="$(
  cd "$CANVAS_RUNTIME_DIR" &&
    find src host-env.ts vite.artifact.config.ts pnpm-lock.yaml -type f 2>/dev/null | LC_ALL=C sort | xargs cat | cksum | cut -d' ' -f1
)"
cache_dir="$CANVAS_RUNTIME_DIR/.artifact-runtime/$CANVAS_THEME-fonts$fonts-$sources_sum"
if [ ! -s "$cache_dir/canvas-runtime.js" ] || [ ! -s "$cache_dir/canvas-runtime.css" ]; then
  CANVAS_ARTIFACT_PART=runtime CANVAS_ARTIFACT_OUT="$build_dir/runtime" CANVAS_ARTIFACT_FONTS="$fonts" vite_build ||
    fail_build "runtime"
  if [ ! -s "$build_dir/runtime/canvas-runtime.js" ] || [ ! -s "$build_dir/runtime/canvas-runtime.css" ]; then
    fail_build "runtime"
  fi
  rm -rf "$CANVAS_RUNTIME_DIR/.artifact-runtime"
  mkdir -p "$cache_dir"
  cp "$build_dir/runtime/canvas-runtime.js" "$build_dir/runtime/canvas-runtime.css" "$cache_dir/"
fi

CANVAS_ARTIFACT_PART=canvas CANVAS_ARTIFACT_OUT="$build_dir/canvas" CANVAS_ARTIFACT_FILE="$file" vite_build ||
  fail_build "canvas"
[ -s "$build_dir/canvas/$name.canvas.js" ] || fail_build "canvas"

cp "$cache_dir/canvas-runtime.js" "$cache_dir/canvas-runtime.css" "$build_dir/canvas/$name.canvas.js" "$out/"

# Page title: the artifact's name in the viewer's tab and gallery. Without
# --title it is derived from the file name (kebab-case words capitalised,
# existing capitals kept).
[ -z "$title" ] && title="$(printf '%s' "$name" | tr '_-' '  ' | awk '{ for (i = 1; i <= NF; i++) $i = toupper(substr($i, 1, 1)) substr($i, 2); print }')"
html_escape() {
  printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}
js_string() {
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e "s/'/\\\\'/g"
}

# A fragment, not a document: the artifact host supplies the doctype, <head>
# and <body>. The gutter uses the host's safe-area contract, which the
# viewport-fit meta promises.
cat >"$out/$name.html" <<PAGE
<title>$(html_escape "$title")</title>
<meta name="claude:viewport-fit-sides" content="cover">
<link rel="stylesheet" href="canvas-runtime.css">
<style>
  body { background: var(--mantine-color-body, Canvas); color: var(--mantine-color-text, CanvasText); }
  #root {
    box-sizing: border-box;
    max-width: 1280px;
    margin: 0 auto;
    padding-block: 20px 40px;
    padding-left: max(clamp(16px, 4vw, 64px), env(safe-area-inset-left, 0px));
    padding-right: max(clamp(16px, 4vw, 64px), env(safe-area-inset-right, 0px));
  }
</style>
<div id="root"></div>
<script type="module">
  import Canvas from './$(js_string "$name").canvas.js';
  import { mountCanvas } from './canvas-runtime.js';
  mountCanvas(Canvas, { name: '$(js_string "$name")' });
</script>
PAGE

files_json() {
  if command -v jq >/dev/null 2>&1; then
    jq -cn --arg c "$name.canvas.js" "$1"
  fi
}

cat <<EOF2
Artifact page: $out/$name.html
Publish it with the Artifact tool, using these parameters:
  file_path: $out/$name.html
  root:      $out
  files:     $(files_json '{($c): $c, "canvas-runtime.js": "canvas-runtime.js", "canvas-runtime.css": "canvas-runtime.css"}')
After the first publish, the runtime files are already there; to update, republish the same file_path with:
  root:      $out
  files:     $(files_json '{($c): $c}')
EOF2

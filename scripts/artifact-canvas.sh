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

# An option that takes a value must have one; `shift 2` with one argument left
# fails without shifting, which would loop forever.
need_value() {
  if [ "$2" -lt 2 ]; then
    echo "artifact-canvas: $1 needs a value" >&2
    usage >&2
    exit 64
  fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    --out) need_value "$1" $#; out="$2"; shift 2 ;;
    --title) need_value "$1" $#; title="$2"; shift 2 ;;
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
# and reused. The key covers the sources so a changed shim is never served
# stale. Builds can overlap (two canvases, two sessions), so an entry is
# assembled beside the cache and moved into place in one step, and only
# entries for sources that no longer exist are pruned.
sources_sum="$(
  cd "$CANVAS_RUNTIME_DIR" &&
    find src host-env.ts vite.artifact.config.ts pnpm-lock.yaml -type f 2>/dev/null | LC_ALL=C sort | xargs cat | cksum | cut -d' ' -f1
)"
cache_root="$CANVAS_RUNTIME_DIR/.artifact-runtime"
cache_dir="$cache_root/$CANVAS_THEME-fonts$fonts-$sources_sum"
if [ ! -s "$cache_dir/canvas-runtime.js" ] || [ ! -s "$cache_dir/canvas-runtime.css" ]; then
  CANVAS_ARTIFACT_PART=runtime CANVAS_ARTIFACT_OUT="$build_dir/runtime" CANVAS_ARTIFACT_FONTS="$fonts" vite_build ||
    fail_build "runtime"
  if [ ! -s "$build_dir/runtime/canvas-runtime.js" ] || [ ! -s "$build_dir/runtime/canvas-runtime.css" ]; then
    fail_build "runtime"
  fi
  mkdir -p "$cache_root" || exit 1
  staging="$(mktemp -d "$cache_root/.staging.XXXXXX")" || exit 1
  cp "$build_dir/runtime/canvas-runtime.js" "$build_dir/runtime/canvas-runtime.css" "$staging/" || exit 1
  # Losing the race to an identical build is fine; keep whichever landed.
  mv "$staging" "$cache_dir" 2>/dev/null || rm -rf "$staging"
  for stale in "$cache_root"/*; do
    case "$stale" in
      *-"$sources_sum") ;;
      *) rm -rf "$stale" ;;
    esac
  done
fi

CANVAS_ARTIFACT_PART=canvas CANVAS_ARTIFACT_OUT="$build_dir/canvas" CANVAS_ARTIFACT_FILE="$file" vite_build ||
  fail_build "canvas"
[ -s "$build_dir/canvas/$name.canvas.js" ] || fail_build "canvas"

# Whether <out> already holds this exact runtime decides which update
# instructions are safe to print at the end: a runtime that changed since the
# last build here (theme, fonts, tool update) has to be published again.
runtime_unchanged=0
if cmp -s "$cache_dir/canvas-runtime.js" "$out/canvas-runtime.js" && cmp -s "$cache_dir/canvas-runtime.css" "$out/canvas-runtime.css"; then
  runtime_unchanged=1
fi

if ! cp "$cache_dir/canvas-runtime.js" "$cache_dir/canvas-runtime.css" "$build_dir/canvas/$name.canvas.js" "$out/"; then
  echo "artifact-canvas: could not write the build into $out" >&2
  exit 1
fi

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
  // Imported dynamically so a canvas that fails to load (a missing file, an
  // import the runtime does not export, a throw at module scope) shows the
  // error instead of a blank page. Errors while rendering are caught by the
  // runtime's own boundary.
  const name = '$(js_string "$name")';
  try {
    const [canvas, runtime] = await Promise.all([import('./' + name + '.canvas.js'), import('./canvas-runtime.js')]);
    runtime.mountCanvas(canvas.default, { name });
  } catch (error) {
    const panel = document.createElement('div');
    panel.style.cssText = 'font: 13px/1.5 ui-monospace, SFMono-Regular, Menlo, monospace';
    const heading = document.createElement('h1');
    heading.style.cssText = 'font-size: 18px; font-weight: 600; margin: 0 0 8px';
    heading.textContent = 'Failed to load ' + name;
    const detail = document.createElement('pre');
    detail.style.cssText = 'white-space: pre-wrap; margin: 0';
    detail.textContent = (error && (error.stack || error.message)) || String(error);
    panel.append(heading, detail);
    document.getElementById('root').replaceChildren(panel);
    console.error(error);
  }
</script>
PAGE

files_json() {
  if command -v jq >/dev/null 2>&1; then
    jq -cn --arg c "$name.canvas.js" "$1"
  fi
}

all_files="$(files_json '{($c): $c, "canvas-runtime.js": "canvas-runtime.js", "canvas-runtime.css": "canvas-runtime.css"}')"
canvas_only="$(files_json '{($c): $c}')"

cat <<EOF2
Artifact page: $out/$name.html
Publish it with the Artifact tool, using these parameters:
  file_path: $out/$name.html
  root:      $out
  files:     $all_files
EOF2
if [ "$runtime_unchanged" -eq 1 ]; then
  cat <<EOF2
If this canvas is already published from this directory, the runtime has not changed since; to update it, republish the same file_path with:
  root:      $out
  files:     $canvas_only
EOF2
else
  echo "The runtime files in this directory are new or changed, so publish all three files even if this canvas is already published."
fi

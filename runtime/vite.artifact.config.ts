import { existsSync } from 'node:fs';
import { basename, isAbsolute, join } from 'node:path';
import { fileURLToPath, URL } from 'node:url';
import { defineConfig, type Plugin, type UserConfig } from 'vite';
import react from '@vitejs/plugin-react';
import { canvasTheme, themeBundlesFonts } from './host-env';

/**
 * Build config for canvases published as Claude artifacts. Driven by
 * scripts/artifact-canvas.sh, which runs it twice:
 *
 *   CANVAS_ARTIFACT_PART=runtime   builds src/artifact-runtime.tsx into
 *                                  canvas-runtime.js + canvas-runtime.css. The
 *                                  same for every canvas, so the script caches it.
 *   CANVAS_ARTIFACT_PART=canvas    compiles CANVAS_ARTIFACT_FILE into
 *                                  <name>.canvas.js, with `cursor/canvas`,
 *                                  the JSX runtime and `react` left as
 *                                  imports of ./canvas-runtime.js.
 *
 *   CANVAS_ARTIFACT_OUT    output directory (required)
 *   CANVAS_ARTIFACT_FONTS  "0" to leave the self-hosted fonts out of the runtime
 */

const RUNTIME_DIR = fileURLToPath(new URL('.', import.meta.url));
const RUNTIME_MODULE = './canvas-runtime.js';
const THEME = canvasTheme();

const part = process.env.CANVAS_ARTIFACT_PART;
const outDir = process.env.CANVAS_ARTIFACT_OUT;
if (!outDir || !isAbsolute(outDir)) {
  throw new Error(`CANVAS_ARTIFACT_OUT must be an absolute directory (got: ${outDir ?? 'unset'})`);
}

const includeFonts = themeBundlesFonts(THEME) && process.env.CANVAS_ARTIFACT_FONTS !== '0';

function stripFonts(): Plugin {
  return {
    name: 'canvas-cli:strip-fonts',
    enforce: 'pre',
    transform(_code, id) {
      if (!includeFonts && id.endsWith('/src/fonts.css')) return { code: '', map: null };
      return null;
    },
  };
}

const shared: UserConfig = {
  root: RUNTIME_DIR,
  publicDir: false,
  define: {
    __CANVAS_PROJECTS_DIR__: JSON.stringify(''),
    __CANVAS_THEME__: JSON.stringify(THEME),
    __CANVAS_EXPORT_PATH__: 'undefined',
    // Library builds do not get this replaced for them.
    'process.env.NODE_ENV': JSON.stringify('production'),
  },
  logLevel: 'warn',
};

function runtimeConfig(): UserConfig {
  return {
    ...shared,
    plugins: [stripFonts(), react()],
    build: {
      outDir,
      emptyOutDir: true,
      lib: {
        entry: join(RUNTIME_DIR, 'src', 'artifact-runtime.tsx'),
        formats: ['es'],
        fileName: () => 'canvas-runtime.js',
        cssFileName: 'canvas-runtime',
      },
      // Fonts referenced from fonts.css become data URLs inside the stylesheet.
      assetsInlineLimit: () => true,
      cssCodeSplit: false,
      chunkSizeWarningLimit: 10_000,
      sourcemap: false,
    },
  };
}

function canvasConfig(): UserConfig {
  const canvasFile = process.env.CANVAS_ARTIFACT_FILE;
  if (!canvasFile || !isAbsolute(canvasFile) || !existsSync(canvasFile)) {
    throw new Error(`CANVAS_ARTIFACT_FILE must be an absolute path to an existing .canvas.tsx (got: ${canvasFile ?? 'unset'})`);
  }
  const name = basename(canvasFile).replace(/\.canvas\.tsx$/, '');
  // `react` itself is here although canvases may not import it: the automatic
  // JSX transform falls back to `createElement` from `react` for a spread
  // followed by an explicit key, and unless that import is external React's
  // whole production build is inlined into the canvas module.
  const external = ['cursor/canvas', 'react/jsx-runtime', 'react'];
  return {
    ...shared,
    plugins: [react()],
    build: {
      outDir,
      emptyOutDir: true,
      lib: {
        entry: canvasFile,
        formats: ['es'],
        fileName: () => `${name}.canvas.js`,
      },
      rollupOptions: {
        external,
        output: { paths: Object.fromEntries(external.map((id) => [id, RUNTIME_MODULE])) },
      },
      // Readable output: the agent reads this file before publishing it.
      minify: false,
      sourcemap: false,
    },
  };
}

export default defineConfig(() => {
  if (part === 'runtime') return runtimeConfig();
  if (part === 'canvas') return canvasConfig();
  throw new Error(`CANVAS_ARTIFACT_PART must be "runtime" or "canvas" (got: ${part ?? 'unset'})`);
});

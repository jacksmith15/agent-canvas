import '@mantine/core/styles.css';
import '@mantine/charts/styles.css';
import './fonts.css';

import { StrictMode, useEffect, useState, type ComponentType } from 'react';
import { createRoot } from 'react-dom/client';
import { MantineProvider } from '@mantine/core';

import { setHostedCanvasPath } from './canvas-id';
import { ErrorBoundary } from './ErrorBoundary';
import { DEFAULT_COLOR_SCHEME, hostCssVariables, hostTheme } from './host-theme';

/**
 * Shared runtime for canvases published as Claude artifacts
 * (vite.artifact.config.ts, scripts/artifact-canvas.sh).
 *
 * Unlike the single-file export, the canvas is not bundled in. This module is
 * built once per theme into `canvas-runtime.js` and is the same file for every
 * canvas; each canvas is compiled separately into a small ES module whose
 * `cursor/canvas` and `react/jsx-runtime` imports are rewritten to point here.
 * That keeps the per-canvas files small enough for an agent to read before it
 * publishes them, and lets a republish send only the canvas module.
 *
 * So this module must export everything a compiled canvas can import: the
 * whole `cursor/canvas` surface, the automatic JSX runtime, and the one
 * `react` export that transform falls back to. The page then
 * calls `mountCanvas` with the canvas's default export.
 */
export * from './cursor-canvas';
export { Fragment, jsx, jsxs } from 'react/jsx-runtime';
// What compiled JSX can import from `react` itself; see vite.artifact.config.ts.
export { createElement } from 'react';

type Scheme = 'light' | 'dark';

/**
 * The artifact viewer sets `data-theme` on the root element when the reader
 * picked a theme explicitly and leaves it unset for "system", where only the
 * media query tells light from dark.
 */
function viewerScheme(): Scheme {
  const explicit = document.documentElement.getAttribute('data-theme');
  if (explicit === 'light' || explicit === 'dark') return explicit;
  return window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
}

function useViewerScheme(): Scheme {
  const [scheme, setScheme] = useState<Scheme>(viewerScheme);
  useEffect(() => {
    const update = () => setScheme(viewerScheme());
    const observer = new MutationObserver(update);
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme'] });
    const media = window.matchMedia('(prefers-color-scheme: dark)');
    media.addEventListener('change', update);
    return () => {
      observer.disconnect();
      media.removeEventListener('change', update);
    };
  }, []);
  return scheme;
}

function Host({ Canvas, name }: { Canvas: ComponentType; name: string }) {
  const viewer = useViewerScheme();
  // A preset with a fixed scheme (oxide: dark) keeps it; otherwise follow the
  // viewer. Forced either way, so a value Mantine persisted earlier never wins.
  const scheme = DEFAULT_COLOR_SCHEME === 'auto' ? viewer : DEFAULT_COLOR_SCHEME;
  return (
    <MantineProvider
      theme={hostTheme}
      cssVariablesResolver={hostCssVariables}
      defaultColorScheme={scheme}
      forceColorScheme={scheme}
    >
      <ErrorBoundary path={`${name}.canvas.tsx`}>
        <Canvas />
      </ErrorBoundary>
    </MantineProvider>
  );
}

export interface MountOptions {
  /** Canvas name (`foo` for `foo.canvas.tsx`); scopes `useCanvasState`. */
  name: string;
  /** Mount point. Defaults to `#root`. */
  root?: HTMLElement | null;
}

export function mountCanvas(Canvas: ComponentType, options: MountOptions): void {
  const container = options.root ?? document.getElementById('root');
  if (!container) throw new Error('Root element #root not found');
  if (typeof Canvas !== 'function') {
    throw new Error(`${options.name}.canvas.tsx must default-export a React component (found ${typeof Canvas}).`);
  }
  setHostedCanvasPath(`${options.name}.canvas.tsx`);
  createRoot(container).render(
    <StrictMode>
      <Host Canvas={Canvas} name={options.name} />
    </StrictMode>,
  );
}

import { build } from 'esbuild';

// Bundles CodeMirror 6 + the otto pceas language mode into one IIFE file.
// The output is COMMITTED (web/vendor/otto-editor.js) so CI and build.sh
// never need node — rerun `npm run build` here only when changing the
// editor or upgrading CodeMirror.
await build({
  entryPoints: ['src/main.js'],
  bundle: true,
  minify: true,
  format: 'iife',
  target: 'es2020',
  legalComments: 'none',
  outfile: '../web/vendor/otto-editor.js',
  logLevel: 'info',
});

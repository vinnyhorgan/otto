import { build } from 'esbuild';
import { readFileSync } from 'node:fs';

// MIT requires the notice to ship with the code, and the bundle IS what
// ships — CodeMirror's sources carry no inline banner for esbuild to keep,
// so we prepend the notice ourselves from the vendored copy.
const notice = readFileSync('../web/vendor/LICENSE.codemirror', 'utf8').trimEnd();
const banner =
  '/*\n' +
  ' * This file bundles CodeMirror 6 (https://codemirror.net/) together with\n' +
  " * otto's own pceas language mode and theme (GPLv2, see the otto sources).\n" +
  ' *\n' +
  ' * CodeMirror is distributed under the MIT License:\n' +
  ' *\n' +
  notice.split('\n').map((l) => (l ? ' * ' + l : ' *')).join('\n') +
  '\n */\n';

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
  legalComments: 'eof',   // keep any upstream banner that does appear
  banner: { js: banner },
  outfile: '../web/vendor/otto-editor.js',
  logLevel: 'info',
});

// Bundles the main process, workers, preload, and window into dist/.
import * as esbuild from 'esbuild';
import { cpSync, mkdirSync } from 'node:fs';

const production = process.argv.includes('--production');
const common = { bundle: true, sourcemap: !production, minify: production, logLevel: 'warning', target: 'es2022' };

mkdirSync('dist', { recursive: true });
await Promise.all([
  esbuild.build({ ...common, entryPoints: ['src/main/main.ts'], outfile: 'dist/main.js', platform: 'node', format: 'cjs', external: ['electron'] }),
  esbuild.build({ ...common, entryPoints: ['src/main/preload.ts'], outfile: 'dist/preload.js', platform: 'node', format: 'cjs', external: ['electron'] }),
  esbuild.build({ ...common, entryPoints: ['src/main/resultsWorker.ts'], outfile: 'dist/resultsWorker.js', platform: 'node', format: 'cjs' }),
  esbuild.build({ ...common, entryPoints: ['src/main/scanWorker.ts'], outfile: 'dist/scanWorker.js', platform: 'node', format: 'cjs' }),
  esbuild.build({ ...common, entryPoints: ['src/renderer/App.tsx'], outfile: 'dist/renderer.js', platform: 'browser', format: 'iife',
    jsx: 'automatic', define: { 'process.env.NODE_ENV': production ? '"production"' : '"development"' } }),
  esbuild.build({ ...common, entryPoints: ['src/renderer/stage/StageApp.tsx'], outfile: 'dist/stage.js', platform: 'browser', format: 'iife',
    jsx: 'automatic', define: { 'process.env.NODE_ENV': production ? '"production"' : '"development"' } }),
]);
cpSync('src/renderer/index.html', 'dist/index.html');
cpSync('src/renderer/styles.css', 'dist/styles.css');
cpSync('src/renderer/stage/stage.html', 'dist/stage.html');
cpSync('src/renderer/stage/stage.css', 'dist/stage.css');

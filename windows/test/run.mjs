// Bundles each test file and runs them with Node's test runner.
import * as esbuild from 'esbuild';
import { readdirSync } from 'node:fs';
import { spawnSync } from 'node:child_process';

const tests = readdirSync('test').filter((f) => f.endsWith('.test.ts'));
await Promise.all(tests.map((f) => esbuild.build({
  entryPoints: [`test/${f}`], bundle: true, platform: 'node', format: 'cjs', outfile: `build-test/${f.replace('.ts', '.cjs')}`, logLevel: 'warning',
})));
const result = spawnSync(process.execPath, ['--test', ...tests.map((f) => `build-test/${f.replace('.ts', '.cjs')}`)], { stdio: 'inherit' });
process.exit(result.status ?? 1);

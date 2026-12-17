'use strict';

const test = require('node:test');
const assert = require('node:assert');
const path = require('path');
const { spawn } = require('child_process');

test('bridge shuts down cleanly when the Mac app goes away', { skip: process.platform === 'win32', timeout: 10000 }, async () => {
  const script = `
    process.on('SIGTERM', () => { console.log('clean shutdown'); process.exit(0); });
    setInterval(() => {}, 1000);
    console.log('ready');`;
  const child = spawn(process.execPath, ['--require', path.join(__dirname, 'parent-watch.js'), '-e', script]);
  let output = '';
  child.stdout.on('data', (chunk) => {
    output += chunk;
    if (String(chunk).includes('ready')) child.stdin.end();
  });
  const code = await new Promise((resolve) => child.on('close', resolve));
  assert.strictEqual(code, 0);
  assert.match(output, /clean shutdown/);
});

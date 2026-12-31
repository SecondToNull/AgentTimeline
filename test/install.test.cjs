'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { execFileSync } = require('node:child_process');

const repo = path.resolve(__dirname, '..');
const installer = path.join(repo, 'install.cjs');
const mac = process.platform === 'darwin';

test('Native install and update, isolated skill entrypoints and uninstall', {
  skip: !['win32', 'darwin'].includes(process.platform)
}, t => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'Timeline QA 测试 '));
  t.after(() => fs.rmSync(home, { force: true, recursive: true, maxRetries: 5 }));
  const root = path.join(home, '.agent-timeline');
  const app = path.join(root, mac ? 'AgentTimeline.app' : 'AgentTimeline.exe');
  const install = (...args) => execFileSync(process.execPath, [installer, ...args, '--sandbox', home],
    { stdio: 'pipe', timeout: 180000 });
  const skill = tool => path.join(home, tool, 'skills', 'agent-timeline', 'SKILL.md');
  const adapters = { '.agents': 'codex', '.claude': 'claude', '.qoder': 'qoder' };
  const cli = (...args) => execFileSync(process.execPath, [path.join(root, 'timeline.cjs'), ...args],
    { encoding: 'utf8' }).trim();

  install();
  assert.ok(fs.existsSync(app));
  const sources = [];
  for (const [dir, source] of Object.entries(adapters)) {
    const body = fs.readFileSync(skill(dir), 'utf8');
    assert.ok(body.includes('timeline.cjs') && body.includes('start ' + source));
    assert.ok(!body.includes('{{'));
    const id = cli('start', source, 'Test', 'First', 'Second');
    cli('update', id, '1', 'Testing');
    sources.push(JSON.parse(cli('show', id)).source);
  }
  assert.deepEqual(sources, ['Codex', 'Claude Code', 'Qoder']);
  const before = fs.readFileSync(skill('.agents'), 'utf8');
  install();
  assert.equal(fs.readFileSync(skill('.agents'), 'utf8'), before);
  assert.equal(fs.readdirSync(path.join(root, 'tasks')).length, 3);

  if (mac) {
    execFileSync('codesign', ['--verify', '--strict', app]);
    const check = path.join(home, 'check');
    execFileSync('swiftc', ['macos/Timeline.swift', 'macos/TaskFeed.swift', 'test/main.swift', '-o', check],
      { cwd: repo, timeout: 60000 });
    execFileSync(check, [path.join(root, 'tasks')]);
  } else {
    execFileSync(app, ['--check'], { timeout: 20000 });
  }

  fs.appendFileSync(skill('.qoder'), '\nLocal edit\n');
  assert.throws(() => install());
  install('uninstall');
  assert.equal(fs.existsSync(app), false);
  assert.equal(fs.existsSync(skill('.agents')), false);
  assert.equal(fs.existsSync(skill('.claude')), false);
  assert.ok(fs.readFileSync(skill('.qoder'), 'utf8').includes('Local edit'));
  assert.equal(fs.readdirSync(path.join(root, 'tasks')).length, 3);
  install('uninstall');
});

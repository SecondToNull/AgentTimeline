'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, execFile } = require('node:child_process');
const run = require('node:util').promisify(execFile);

function fixture(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'Agent Timeline 测试 '));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const cli = path.join(dir, 'timeline.cjs');
  fs.copyFileSync(path.join(__dirname, '..', 'timeline.cjs'), cli);
  const command = (...args) => execFileSync(process.execPath, [cli, ...args], {
    encoding: 'utf8', stdio: 'pipe'
  }).trim();
  return { cli, command, read: id => JSON.parse(command('show', id)) };
}

test('Conversations are independent, including identical titles and missing plans', async t => {
  const { cli, command, read } = fixture(t);
  const ids = await Promise.all(['codex', 'qoder', 'claude'].map(async source =>
    (await run(process.execPath, [cli, 'start', source, '回归测试'])).stdout.trim()));
  assert.equal(new Set(ids).size, 3);
  assert.deepEqual(ids.map(id => read(id).source), ['Codex', 'Qoder', 'Claude Code']);
  command('update', ids[0], '0', '等待验证');
  assert.equal(read(ids[0]).phase, 'running');
  assert.deepEqual(read(ids[1]).steps, []);
  command('plan', ids[0], '1', '准备', '测试', '核对');
  assert.equal(read(ids[0]).completed, 1);
  assert.throws(() => command('update', ids[0], '4'));
  assert.equal(read(ids[0]).completed, 1);
  assert.throws(() => command('done', '../example'));
  assert.throws(() => command('start', 'other', 'title'));
});

test('Only explicit questions pause tasks. Completed tasks cannot reopen on a late update', t => {
  const { command, read } = fixture(t);
  const id = command('start', 'codex', 'Check', 'Check file', 'Test');
  command('block', id, 'Build unavailable');
  assert.throws(() => command('wait', id, 'Still checking'));
  assert.equal(read(id).phase, 'blocked');
  command('wait', id, '继续吗？');
  assert.equal(read(id).phase, 'waiting');
  command('update', id, '1', 'Testing');
  assert.equal(read(id).phase, 'running');
  command('done', id, 'OK');
  command('done', id);
  assert.equal(read(id).completed, 2);
  assert.equal(read(id).note, 'OK');
  assert.throws(() => command('update', id, '1'));
  assert.throws(() => command('stop', id));
  assert.equal(read(id).phase, 'done');
});

test('Concurrent writes cannot overwrite a terminal state', async t => {
  const { cli, command, read } = fixture(t);
  const id = command('start', 'qoder', '整理文档');
  const results = await Promise.allSettled([
    run(process.execPath, [cli, 'stop', id]),
    run(process.execPath, [cli, 'done', id])
  ]);
  assert.equal(results.filter(result => result.status === 'fulfilled').length, 1);
  assert.ok(['stopped', 'done'].includes(read(id).phase));
});

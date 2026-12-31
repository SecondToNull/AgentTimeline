#!/usr/bin/env node
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { randomUUID } = require('node:crypto');

const tasks = path.join(__dirname, 'tasks');
const tools = new Map([['codex', 'Codex'], ['qoder', 'Qoder'], ['claude', 'Claude Code']]);
const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;

function requireValue(condition, message) {
  if (!condition) throw new Error(message);
}

function summary(value, size = 160) {
  const text = (value || '').trim();
  requireValue(text.length > 0 && text.length <= size && !/[\u0000-\u001f]/.test(text),
    'Use a short, single-line summary (up to ' + size + ' characters).');
  return text;
}

function plan(labels) {
  requireValue(labels.length <= 64, 'At most 64 steps per task.');
  return labels.map(label => summary(label, 80));
}

function update(task, command, args) {
  const final = command === 'done' || command === 'stop';
  const phase = command === 'stop' ? 'stopped' : command;
  if (final && task.phase === phase) return;
  requireValue(!['done', 'stopped'].includes(task.phase), 'This task has already ended.');
  if (command === 'update' || command === 'plan') {
    const count = args.shift();
    if (command === 'plan') task.steps = plan(args.splice(0));
    requireValue(/^\d+$/.test(count) && Number(count) < Math.max(1, task.steps.length),
      'Supply the number of finished steps. Use done for the last one.');
    task.completed = Number(count);
    task.phase = 'running';
  } else if (command === 'wait') {
    requireValue(/[?？]$/.test(summary(args[0])), 'Send a direct question ending in ? or ？.');
    task.phase = 'waiting';
  } else if (command === 'block') {
    summary(args[0]);
    task.phase = 'blocked';
  } else {
    requireValue(final, 'Unknown operation.');
    if (command === 'done') task.completed = task.steps.length;
    task.phase = phase;
  }
  requireValue(args.length <= 1, 'Enclose the message in quotes.');
  task.note = args.length ? summary(args[0]) : '';
  task.updated = Math.max(Date.now(), task.updated + 1);
}

// Serialize updates to the same task. Readers only see complete snapshots.
function write(id, change) {
  const name = path.join(tasks, id + '.json');
  const temp = name + '.' + process.pid + '.tmp';
  const lock = name + '.lock';
  const until = Date.now() + 3000;
  while (true) {
    try {
      fs.writeFileSync(lock, String(process.pid), { flag: 'wx', mode: 0o600 });
      break;
    } catch (error) {
      if (error.code !== 'EEXIST') throw error;
      if (Date.now() >= until) throw new Error('Task is busy. Retry the update.');
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 20);
    }
  }
  try {
    const task = change(name);
    fs.writeFileSync(temp, JSON.stringify(task) + '\n', { flag: 'wx', mode: 0o600 });
    fs.renameSync(temp, name);
    return task;
  } finally {
    fs.rmSync(lock, { force: true });
    fs.rmSync(temp, { force: true });
  }
}

function main([command, key, ...args]) {
  if (command === 'start') {
    const source = tools.get(key);
    requireValue(source, 'Choose codex, qoder or claude.');
    const title = summary(args.shift(), 80);
    const steps = plan(args);
    const id = randomUUID();
    const now = Date.now();
    fs.mkdirSync(tasks, { recursive: true, mode: 0o700 });
    write(id, () => ({ id, source, title, steps, completed: 0, phase: 'running',
      note: '', created: now, updated: now }));
    console.log(id);
    return;
  }
  requireValue(uuid.test(key), 'Expected a task ID returned by start.');
  if (command === 'show') {
    console.log(fs.readFileSync(path.join(tasks, key + '.json'), 'utf8').trim());
    return;
  }
  const task = write(key, name => {
    const current = JSON.parse(fs.readFileSync(name, 'utf8'));
    requireValue(current.id === key, 'Task ID mismatch.');
    update(current, command, args);
    return current;
  });
  console.log(task.phase, task.steps.length ? task.completed + '/' + task.steps.length : '');
}

try {
  main(process.argv.slice(2));
} catch (error) {
  console.error(error.code ? 'AgentTimeline: ' + error.code : error.message);
  process.exitCode = 1;
}

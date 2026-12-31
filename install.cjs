#!/usr/bin/env node
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { execFileSync, spawn } = require('node:child_process');
const { createHash } = require('node:crypto');

const mac = process.platform === 'darwin';
const label = 'app.agenttimeline.desktop';
const product = mac ? 'AgentTimeline.app' : 'AgentTimeline.exe';
const roots = { codex: '.agents', qoder: '.qoder', claude: '.claude' };
const args = process.argv.slice(2);
const remove = args[0] === 'uninstall';
if (remove) args.shift();
const sandbox = args[0] === '--sandbox' && args.length === 2 && args[1];
if (!['darwin', 'win32'].includes(process.platform) || (args.length && !sandbox)) {
  console.error('AgentTimeline supports macOS and Windows. Usage: node install.cjs [uninstall]');
  process.exit(1);
}
const home = sandbox ? path.resolve(sandbox) : os.homedir();
const root = path.join(home, '.agent-timeline');
const manifest = path.join(root, 'installed.json');
const startup = mac
  ? path.join(home, 'Library', 'LaunchAgents', label + '.plist')
  : path.join(sandbox ? home : process.env.APPDATA, 'Microsoft', 'Windows', 'Start Menu',
      'Programs', 'Startup', 'AgentTimeline.lnk');
const binary = path.join(root, product);
const skills = Object.entries(roots).map(([source, dir]) => ({
  source, file: path.join(home, dir, 'skills', 'agent-timeline', 'SKILL.md')
}));

function exec(program, argv, options = {}) {
  return execFileSync(program, argv, { windowsHide: true, stdio: 'pipe', ...options });
}

function hash(file) {
  return createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}

function build(stage) {
  const out = path.join(stage, product);
  if (mac) {
    if (+os.release().split('.')[0] < 23) throw new Error('macOS 14 or later is required.');
    const src = path.join(__dirname, 'macos');
    const swift = fs.readdirSync(src).filter(f => f.endsWith('.swift')).map(f => path.join(src, f));
    const contents = path.join(out, 'Contents');
    fs.mkdirSync(path.join(contents, 'MacOS'), { recursive: true });
    fs.copyFileSync(path.join(src, 'Info.plist'), path.join(contents, 'Info.plist'));
    const arch = process.arch === 'arm64' ? 'arm64' : 'x86_64';
    exec('/usr/bin/xcrun', ['swiftc', '-swift-version', '5', '-O', '-target', arch + '-apple-macosx14.0',
      ...swift, '-o', path.join(contents, 'MacOS', 'AgentTimeline')], { stdio: 'inherit' });
    exec('/usr/bin/codesign', ['--force', '--sign', '-', out]);
    exec('/usr/bin/codesign', ['--verify', '--strict', out]);
  } else {
    const dotnet = path.join(process.env.SystemRoot, 'Microsoft.NET');
    const compiler = ['Framework64', 'Framework'].map(dir => path.join(dotnet, dir, 'v4.0.30319', 'csc.exe'))
      .find(file => fs.existsSync(file));
    if (!compiler) throw new Error('Windows .NET Framework 4.8 is required.');
    exec(compiler, ['/nologo', '/target:winexe', '/codepage:65001', '/optimize+', '/out:' + out,
      '/r:System.Windows.Forms.dll', '/r:System.Drawing.dll', '/r:System.Web.Extensions.dll',
      path.join(__dirname, 'windows', 'AgentTimeline.cs')], { stdio: 'inherit' });
  }
}

function prepareStartup(target) {
  if (mac) {
    const exe = path.join(binary, 'Contents', 'MacOS', 'AgentTimeline');
    const escaped = exe.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
    fs.writeFileSync(target, '<?xml version="1.0" encoding="UTF-8"?>\n' +
      '<plist version="1.0"><dict><key>Label</key><string>' + label + '</string>' +
      '<key>ProgramArguments</key><array><string>' + escaped + '</string></array>' +
      '<key>RunAtLoad</key><true/></dict></plist>\n', { mode: 0o600 });
    exec('/usr/bin/plutil', ['-lint', target]);
  } else {
    exec('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
      '$ErrorActionPreference="Stop"; $link=(New-Object -ComObject WScript.Shell).CreateShortcut($env:AT_LINK);' +
      '$link.TargetPath=$env:AT_BINARY; $link.Save()'],
    { env: { ...process.env, AT_BINARY: binary, AT_LINK: target } });
  }
}

function stop() {
  if (sandbox) return;
  if (mac) {
    const service = 'gui/' + process.getuid() + '/' + label;
    try { exec('/bin/launchctl', ['print', service]); } catch { return; }
    exec('/bin/launchctl', ['bootout', service]);
  } else if (fs.existsSync(binary)) {
    exec(binary, ['--quit'], { timeout: 12000 });
  }
}

function launch() {
  if (sandbox) return;
  if (mac) {
    exec('/bin/launchctl', ['bootstrap', 'gui/' + process.getuid(), startup]);
  } else {
    const child = spawn(binary, [], { detached: true, stdio: 'ignore', windowsHide: true });
    child.unref();
  }
}

function moveAside(file, backup) {
  // Windows may still be handling the quit event when the installer runs.
  const deadline = Date.now() + 10000;
  for (;;) {
    try {
      fs.renameSync(file, backup);
      return;
    } catch (error) {
      if (mac || file !== binary || !['EPERM', 'EBUSY', 'EACCES'].includes(error.code) ||
          Date.now() >= deadline) throw error;
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 150);
    }
  }
}

function commandLine() {
  const quote = value => "'" + value.replaceAll("'", "'\\''") + "'";
  const cli = path.join(root, 'timeline.cjs');
  return mac ? quote(process.execPath) + ' ' + quote(cli) : 'node "' + cli + '"';
}

function prepare(stage, files) {
  console.log('Building AgentTimeline…');
  build(stage);
  fs.copyFileSync(path.join(__dirname, 'timeline.cjs'), path.join(stage, 'timeline.cjs'));
  const template = fs.readFileSync(path.join(__dirname, 'agent-timeline', 'SKILL.md'), 'utf8');
  const state = { version: 1, skills: {} };
  for (const { source } of skills) {
    const filename = path.join(stage, source);
    const text = template.replaceAll('{{command}}', () => commandLine()).replaceAll('{{source}}', source);
    fs.writeFileSync(filename, text);
    state.skills[source] = hash(filename);
  }
  prepareStartup(path.join(stage, path.basename(startup)));
  fs.writeFileSync(path.join(stage, 'installed.json'), JSON.stringify(state));
  for (const key of files.keys()) {
    if (!fs.existsSync(path.join(stage, key))) throw new Error('Missing component: ' + key);
  }
}

function install(stage) {
  const previous = fs.existsSync(manifest) ? JSON.parse(fs.readFileSync(manifest, 'utf8')) : null;
  if (remove && !previous) {
    console.log('AgentTimeline is already uninstalled.');
    return;
  }
  const files = new Map([[product, binary], ['timeline.cjs', path.join(root, 'timeline.cjs')]]);
  if (!sandbox) files.set(path.basename(startup), startup);
  for (const { source, file } of skills) {
    if (fs.existsSync(file) && hash(file) !== previous?.skills?.[source]) {
      if (!remove) throw new Error('Existing or edited ' + source + ' skill. Move it aside before installing.');
      console.log('Preserved locally edited ' + source + ' skill.');
      continue;
    }
    files.set(source, file);
  }
  if (!previous && [...files.values()].some(file => fs.existsSync(file))) {
    throw new Error('An existing file would be overwritten. Check the AgentTimeline installation paths.');
  }
  files.set('installed.json', manifest);
  if (!remove) prepare(stage, files);
  if (previous) stop();

  // Swap only owned files. Never move the user's task data or parent skill directories.
  const moved = [], placed = [];
  try {
    for (const [key, file] of files) {
      if (fs.existsSync(file)) {
        const backup = path.join(stage, key + '.backup');
        moveAside(file, backup);
        moved.push([file, backup]);
      }
      if (!remove) {
        fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
        fs.renameSync(path.join(stage, key), file);
        placed.push(file);
      }
    }
    if (!remove) launch();
  } catch (error) {
    for (const file of placed.reverse()) fs.rmSync(file, { force: true, recursive: true });
    for (const [file, backup] of moved.reverse()) fs.renameSync(backup, file);
    if (previous) launch();
    throw error;
  }
  // Only discard backups after all changes, including login registration, succeeded.
  for (const [, backup] of moved) {
    fs.rmSync(backup, { recursive: true, force: true, maxRetries: 5 });
  }
  if (remove) {
    for (const { file } of skills) {
      const dir = path.dirname(file);
      if (fs.existsSync(dir) && fs.readdirSync(dir).length === 0) fs.rmdirSync(dir);
    }
    console.log('AgentTimeline removed. Task data retained in ~/.agent-timeline/tasks.');
  } else {
    console.log('AgentTimeline ready · Codex · Qoder · Claude Code. Open a new conversation.');
  }
}

function main() {
  fs.mkdirSync(path.join(root, 'tasks'), { recursive: true, mode: 0o700 });
  const stage = path.join(root, '.install');
  fs.mkdirSync(stage, { mode: 0o700 });
  try {
    install(stage);
  } finally {
    if (!fs.readdirSync(stage).some(name => name.endsWith('.backup'))) {
      fs.rmSync(stage, { recursive: true, force: true, maxRetries: 5 });
    }
  }
}

try { main(); } catch (error) {
  console.error('AgentTimeline: ' + error.message);
  process.exitCode = 1;
}

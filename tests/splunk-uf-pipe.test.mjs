// The Universal Forwarder add-on TA-tenx-pipe: the engine settings its awk script writes from
// the input configuration splunkd sends, the gate and the sender awk scripts, and the input
// script with a stand-in for the engine. These run on Linux. The last tests run the real engine:
// the one inside the add-on that build-addon.sh wrote to the folder TENX_PIPE_ADDON names, or the one
// in the folder TENX_PIPE_ENGINE names. TENX_PIPE_SMALL names an empty file system of a few MB, which
// the tests of a full disk fill.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { createServer, connect } from 'node:net';
import { appendFileSync, chmodSync, closeSync, mkdirSync, mkdtempSync, openSync, readdirSync, readFileSync, readlinkSync, renameSync, rmSync, statSync, symlinkSync, writeFileSync, writeSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
const addon = process.env.TENX_PIPE_ADDON ?? join(here, '..', 'pipelines', 'run', 'modules', 'input',
  'forwarder', 'splunkUF', 'addon', 'TA-tenx-pipe');
const bin = join(addon, 'bin');

const esc = (s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

function input(ckpt, stanzas) {
  const body = Object.entries(stanzas).map(([name, params]) =>
    `<stanza name="tenx_pipe://${name}">` +
    Object.entries(params).map(([k, v]) => `<param name="${k}">${esc(v)}</param>`).join('') +
    '</stanza>').join('');
  return `<input><server_host>app1</server_host><checkpoint_dir>${ckpt}</checkpoint_dir>` +
    `<configuration>${body}</configuration></input>`;
}

const TEMPLATES = { index: 'tenx_dml', disabled: '0' };

function generate(stanzas, { routes = '', ports = '', left = '' } = {}, ckpt = mkdtempSync(join(tmpdir(), 'tenx-pipe-'))) {
  const out = mkdtempSync(join(tmpdir(), 'tenx-conf-'));
  const r = spawnSync('awk', ['-v', 'home=/opt/ta', '-v', 'arch=x86_64', '-v', `routes=${routes}`, '-v', `ports=${ports}`, '-v', `left=${left}`, '-v', `out=${out}`, '-f', join(bin, 'tenx_pipe.awk')],
    { input: input(ckpt, stanzas), encoding: 'utf8' });
  const sources = Object.fromEntries(readdirSync(out).filter((name) => name !== '.shell').map((name) =>
    [name, Object.fromEntries(readFileSync(join(out, name), 'utf8').split('\n').filter(Boolean)
      .map((line) => [line.slice(0, line.indexOf('=')), line.slice(line.indexOf('=') + 1)]))]));
  const shell = join(out, '.shell');
  return {
    code: r.status, stderr: r.stderr, ckpt, sources, settings: Object.values(sources)[0], shellFile: shell,
    shell: existsSync(shell) ? readFileSync(shell, 'utf8') : '',
  };
}

test('the settings of the engine follow the stanzas', () => {
  const r = generate({
    templates: { ...TEMPLATES, buffer_limit: '64M' },
    a: { path: '/var/log/a b/*.log', start: 'head', index: 'main', host: 'web1', event_start: '^\\d{4}="<&/' },
  });
  assert.equal(r.code, 0, r.stderr);
  assert.deepEqual(r.settings, {
    path: '/var/log/a b/*.log', start: 'head', event_start: '^\\d{4}="<&/',
    stanza: 'tenx_pipe://a', host: 'web1', index: 'main',
    templates_stanza: 'tenx_pipe://templates', templates_host: 'app1', templates_index: 'tenx_dml',
    spool: join(r.ckpt, 'a', 'spool'), positions: join(r.ckpt, 'a', 'positions'), limit: String(64 * 1024 * 1024),
  });
});

test('each rule a props.conf names has an engine with its own port and field profile', () => {
  const stanzas = { templates: TEMPLATES, routed: { disabled: '0' } };
  const ports = 'routed 9710 routed_sysmon 9711 routed_windows_security_xml 9712';
  const r = generate(stanzas, { routes: 'routed', ports });
  assert.equal(r.code, 0, r.stderr);
  assert.deepEqual(r.sources, { routed: {
    format: 'rfs', port: '9710', stanza: 'tenx_pipe://routed', host: 'app1',
    templates_stanza: 'tenx_pipe://templates', templates_host: 'app1', templates_index: 'tenx_dml',
    spool: join(r.ckpt, 'routed', 'spool'), limit: String(1024 ** 3),
  } });
  assert.match(r.shell, /^KIND_1=port$/m);
  assert.match(r.shell, /^FIELDS_1=''$/m);
  assert.match(r.shell, /^READ_1=0$/m);
  const two = generate(stanzas, { routes: 'routed_windows_security_xml routed_sysmon', ports, left: 'routed routed_sysmon' });
  assert.equal(two.code, 0, two.stderr);
  assert.match(two.shell, /^FIELDS_1='windows-security-xml'$/m);
  assert.match(two.shell, /^FIELDS_2='sysmon'$/m);
  assert.match(two.shell, /^NAME_3='routed'\nKIND_3=left$/m);
  assert.match(two.shell, /^SOURCES=' 1 2 3'$/m);
  assert.equal(two.sources.routed_windows_security_xml.port, '9712');
  assert.equal(two.sources.routed_sysmon.port, '9711');
  assert.equal(two.sources.routed_sysmon.stanza, 'tenx_pipe://routed');
  assert.equal(two.sources.routed_sysmon.spool, join(two.ckpt, 'routed_sysmon', 'spool'));
  assert.match(generate(stanzas, { left: 'routed_sysmon' }).shell, /^KIND_1=left$/m);
  const none = generate(stanzas);
  assert.equal(none.code, 0, none.stderr);
  assert.deepEqual(none.sources, {});
  assert.match(none.shell, /^SOURCES=''$/m);
  for (const wrong of ['', 'routed_sysmon', 'routed 9710 routed_sysmon routed_x 1']) {
    const w = generate(stanzas, { routes: 'routed_sysmon', ports: wrong });
    assert.equal(w.code, 1);
    assert.match(w.stderr, /remote\.s3\.endpoint of \[rfs:tenx_sysmon\]/);
  }
  const named = generate({ templates: TEMPLATES, routed: { fields: 'fortigate' } }, { routes: 'routed routed_sysmon', ports }).shell;
  assert.match(named, /^FIELDS_1='fortigate'$/m);
  assert.match(named, /^FIELDS_2='sysmon'$/m);
  assert.equal(generate({ templates: TEMPLATES, routed: { path: '/var/log/a.log' } }, { routes: 'routed', ports }).code, 1);
  assert.equal(generate({ templates: TEMPLATES, routed_a: { path: '/var/log/a.log' } }).code, 1);
});

test('each rule has a destination with a path and a port of its own', () => {
  const conf = (name) => readFileSync(join(bin, '..', 'default', name), 'utf8');
  const sent = [...conf('transforms.conf').matchAll(/^\[tenx_compact(\w*)\]\nINGEST_EVAL = .*"rfs:tenx(\w*)"/gm)];
  const taken = [...conf('outputs.conf').matchAll(/^\[rfs:tenx(\w*)\]\n[^[]*?^remote\.s3\.endpoint = http:\/\/127\.0\.0\.1:(\d+)$/gm)];
  assert.equal(sent.length, 3);
  assert.equal(new Set(conf('outputs.conf').match(/^path = .*$/gm)).size, 3);
  for (const [, rule, destination] of sent) assert.equal(rule, destination);
  assert.deepEqual(taken.map((m) => m[1]), sent.map((m) => m[1]));
  assert.deepEqual(taken.map((m) => Number(m[2])), run(9710, 9712));
});

test('settings a stanza leaves out take their defaults', () => {
  const r = generate({ templates: TEMPLATES, a: { path: '/var/log/a.log' } });
  assert.equal(r.code, 0, r.stderr);
  assert.equal(r.settings.start, 'end');
  assert.equal(r.settings.host, 'app1');
  assert.equal(r.settings.limit, String(1024 ** 3));
  assert.ok(!('index' in r.settings) && !('event_start' in r.settings));
  assert.match(r.shell, /^ENGINE='\/opt\/ta\/engine'$/m);
  assert.match(r.shell, /^TENX='\/opt\/ta\/linux_x86_64\/bin\/tenx'$/m);
  assert.match(r.shell, /^FIELDS_1=''$/m);
});

test('read_limit reaches the engine in bytes, and replay is a decimal number', () => {
  const r = generate({
    templates: { ...TEMPLATES, replay: '08' }, a: { path: '/var/log/a.log', read_limit: '20M' },
    b: { path: '/var/log/b.log', read_limit: '0' }, c: { path: '/var/log/c.log' },
    d: { path: '/var/log/d.log', read_limit: '2G' }, e: { path: '/var/log/e.log', read_limit: 'fast' },
  });
  assert.equal(r.code, 0, r.stderr);
  assert.match(r.shell, /^READ_1=20971520B$/m);
  assert.match(r.shell, /^READ_2=0$/m);
  assert.match(r.shell, /^READ_3=2097152B$/m);
  assert.match(r.shell, /^REPLAY=8$/m);
  assert.deepEqual(Object.keys(r.sources).sort(), ['a', 'b', 'c']);
});

test('a value cannot leave its shell quotes', () => {
  const engine = "/opt/it's $(touch x)";
  const r = generate({ templates: { ...TEMPLATES, engine }, a: { path: '/var/log/a.log' } });
  const sh = spawnSync('/bin/sh', ['-c', '. "$1"; printf %s "$ENGINE"', 'sh', r.shellFile], { encoding: 'utf8' });
  assert.equal(sh.stdout, engine);
});

test('an invalid stanza is skipped and the valid ones run', () => {
  const r = generate({
    templates: TEMPLATES,
    newline: { path: '/var/log/x.log\nspool=/etc' },
    relative: { path: 'x.log' },
    regex: { path: '/var/log/x.log', event_start: 'a\nspool=/etc' },
    start: { path: '/var/log/s.log', start: 'middle' },
    fields: { path: '/var/log/r.log', fields: '../x' },
    off: { path: '/var/log/off.log', disabled: '1' },
    good: { path: '/var/log/good.log', fields: 'sysmon' },
    second: { path: '/var/log/second.log', event_start: '^x', host: 'web2' },
    '..': { path: '/var/log/dots.log' },
  });
  assert.equal(r.code, 0, r.stderr);
  assert.deepEqual(Object.keys(r.sources).sort(), ['good', 'second']);
  const { good, second } = r.sources;
  assert.deepEqual([good.path, good.event_start, good.host], ['/var/log/good.log', undefined, 'app1']);
  assert.deepEqual([second.path, second.event_start, second.host], ['/var/log/second.log', '^x', 'web2']);
  assert.equal(good.spool, join(r.ckpt, 'good', 'spool'));
  assert.equal(second.spool, join(r.ckpt, 'second', 'spool'));
  assert.match(r.shell, /^FIELDS_1='sysmon'$/m);
  assert.match(r.shell, /^FIELDS_2=''$/m);
  for (const s of ['newline', 'relative', 'regex', 'start', 'fields', '\\.\\.']) {
    assert.match(r.stderr, new RegExp(`\\[tenx_pipe://${s}\\] skipped: `));
  }
  assert.doesNotMatch(r.stderr, /\/\/off\]/);
});

test('the input exits when no source stanza is valid, or the limit is too small', () => {
  assert.equal(generate({ templates: TEMPLATES, bad: { start: 'head' } }).code, 1);
  assert.equal(generate({ templates: { ...TEMPLATES, buffer_limit: '1M' }, a: { path: '/var/log/a.log' } }).code, 1);
});

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms, false));

// A stand-in for the engine: an engine folder, with a script in place of tenx whose last argument
// is the settings file.
function standIn(home, script) {
  const engine = join(home, 'engine'), tenx = join(engine, 'tenx');
  mkdirSync(engine, { recursive: true });
  writeFileSync(tenx, '#!/bin/sh\nfor settings; do :; done\nd=$(dirname "$settings"); echo $$ > "$d/pid"; echo "$*" > "$d/args"\n' + script);
  chmodSync(tenx, 0o755);
  return { engine };
}

// Starts the input with a stand-in for the engine, writes `line` to a splunkd log and returns
// whether the stand-in and the input still run three seconds later, and after a SIGTERM.
async function endsOn(logFile, line, rotate = false) {
  const home = mkdtempSync(join(tmpdir(), 'tenx-home-'));
  const logs = join(home, 'var', 'log', 'splunk');
  const ckpt = join(home, 'ckpt');
  mkdirSync(logs, { recursive: true });
  mkdirSync(ckpt);
  for (const f of ['splunkd.log', 'splunkd_stderr.log']) writeFileSync(join(logs, f), '');
  const paths = standIn(home, 'exec sleep 60\n');
  const child = spawn('/bin/sh', [join(bin, 'tenx_pipe.sh')],
    { env: { ...process.env, SPLUNK_HOME: home }, stdio: ['pipe', 'ignore', 'inherit'] });
  const exited = new Promise((resolve) => child.on('exit', () => resolve(true)));
  child.stdin.end(input(ckpt, { templates: { ...TEMPLATES, ...paths }, a: { path: '/var/log/a.log' } }));
  const pidfile = join(ckpt, 'a', 'pid');
  for (let i = 0; i < 50 && !existsSync(pidfile); i++) await wait(100);
  await wait(1000);
  const pid = Number(readFileSync(pidfile, 'utf8'));
  if (rotate) {
    renameSync(join(logs, logFile), join(logs, logFile + '.1'));
    writeFileSync(join(logs, logFile), 'first line of the new file\n');
    await wait(1500);
  }
  appendFileSync(join(logs, logFile), line + '\n');
  await wait(3000);
  const runs = (pid) => existsSync(`/proc/${pid}`);
  const after = { engine: runs(pid), input: runs(child.pid) };
  child.kill('SIGTERM');
  await exited;
  await wait(500);
  return { ...after, engineLeft: runs(pid) };
}

const linux = process.platform === 'linux';

test('the engine stops when splunkd logs its shutdown', { skip: !linux }, async () => {
  assert.deepEqual(await endsOn('splunkd.log',
    '12-22-2026 02:16:15.831 +0000 INFO  Shutdown [6012 Shutdown] - Shutting down splunkd'),
  { engine: false, input: true, engineLeft: false });
  assert.deepEqual(await endsOn('splunkd_stderr.log',
    '2026-12-22 02:16:15.767 +0000 Interrupt signal received sent by PID 6109, command="splunk restart"'),
  { engine: false, input: true, engineLeft: false });
});

test('the shutdown line is seen after splunkd.log is rotated', { skip: !linux }, async () => {
  assert.deepEqual(await endsOn('splunkd.log',
    '12-22-2026 02:16:15.831 +0000 INFO  Shutdown [6012 Shutdown] - Shutting down splunkd', true),
  { engine: false, input: true, engineLeft: false });
});

test('the engine goes on through lines that quote the shutdown line', { skip: !linux }, async () => {
  const shutdown = '12-22-2026 02:16:15.831 +0000 INFO  Shutdown [6012 Shutdown] - Shutting down splunkd';
  assert.deepEqual(await endsOn('splunkd.log', [
    '12-22-2026 02:16:15.831 +0000 INFO  TailReader [6012 tailreader0] - Shutting down splunkd',
    `12-22-2026 02:16:15.831 +0000 ERROR ExecProcessor [4603 ExecProcessor] - message from "a.sh" ${shutdown}`,
    '12-22-2026 02:16:15.831 +0000 ERROR ExecProcessor [4603 ExecProcessor] - message from "a.sh" Interrupt signal received',
  ].join('\n')), { engine: true, input: true, engineLeft: false });
});

// A gate that keeps its state between calls. Each connection is
// [local port, remote address as in /proc/net/tcp, state, timer, retransmits].
function gate(indexers) {
  let state = [];
  return (...connections) => {
    const lines = connections.map(([port, remote, st = '01', timer = '00', retransmits = '00000000'], i) =>
      `   ${i}: 030013AC:${port} ${remote} ${st} 00000000:00000000 ${timer}:00000000 ${retransmits}  1000 0 1`);
    const r = spawnSync('awk', ['-f', join(bin, 'tenx_gate.awk')], {
      input: [...indexers.map((a) => `known ${a}`), ...state, '  sl  local_address rem_address   st', ...lines].join('\n') + '\n',
      encoding: 'utf8',
    });
    assert.equal(r.status, 0, r.stderr);
    const [answer, ...rest] = r.stdout.trim().split('\n');
    state = rest;
    return answer;
  };
}
const A = '020013AC:270D', B = '040013AC:270D';
const RETRY = ['01', '01', '00000001'], ZERO_WINDOW = ['01', '04', '00000000'];

test('the gate is open while a connection to an indexer works', () => {
  const g = gate(['172.19.0.2:9997']);
  assert.equal(g(['A001', A]), 'open');
  assert.equal(g(['A001', '0000000000000000FFFF0000' + A]), 'open');
  assert.equal(g(['A001', A, '02']), 'closed');
  assert.equal(g(['A001', B]), 'closed');
  assert.equal(g(), 'closed');
});

test('the gate closes on a connection that sends again or meets a full receiver', () => {
  assert.equal(gate(['172.19.0.2:9997'])(['A001', A, ...RETRY]), 'closed');
  assert.equal(gate(['172.19.0.2:9997'])(['A001', A, ...ZERO_WINDOW]), 'closed');
});

test('an idle connection does not reopen the gate, a new or recovered one does', () => {
  const g = gate(['172.19.0.2:9997']);
  assert.equal(g(['A001', A], ['A002', A]), 'open');
  assert.equal(g(['A001', A, ...RETRY], ['A002', A]), 'closed');
  assert.equal(g(['A002', A]), 'closed');
  assert.equal(g(['A002', A], ['A003', A]), 'open');
  assert.equal(g(['A003', A, ...RETRY]), 'closed');
  assert.equal(g(['A003', A]), 'open');
});

test('the gate finds an indexer at an IPv6 address', () => {
  const at = (address, remote) => gate([address])(['A001', remote]);
  assert.equal(at('[::1]:9997', '00000000000000000000000001000000:270D'), 'open');
  assert.equal(at('[2001:db8::a:12]:9997', 'B80D0120000000000000000012000A00:270D'), 'open');
  assert.equal(at('[fe80::1%eth0]:9997', '000080FE000000000000000001000000:270D'), 'open');
  assert.equal(at('[2001:db8:1:2:3:4:5:6]:9997', 'B80D0120020001000400030006000500:270D'), 'open');
  assert.equal(at('[::ffff:172.19.0.2]:9997', A), 'open');
  assert.equal(at('[::1]:9997', '00000000000000000000000002000000:270D'), 'closed');
  assert.equal(gate(['[::1]:9997'])(['A001', '00000000000000000000000001000000:270D', ...RETRY]), 'closed');
});

test('the gate is open while one of several indexers works, and closed when none is known', () => {
  assert.equal(gate(['172.19.0.2:9997', '172.19.0.4:9997'])(['A001', A, ...RETRY], ['A002', B]), 'open');
  assert.equal(gate([])(['A001', A]), 'closed');
});

function send(text) {
  const r = spawnSync('awk', ['-f', join(bin, 'tenx_send.awk')],
    { input: text, encoding: 'utf8', env: { ...process.env, LC_ALL: 'C' } });
  assert.equal(r.status, 0, r.stderr);
  return { out: r.stdout, count: Number(r.stderr) };
}

test('the sender passes whole events and counts their bytes', () => {
  const one = '<event stanza="a"><data>é</data></event>\n';
  const two = '<event stanza="a"><data>first\nsecond</data></event>\n';
  const cut = '<event stanza="a"><data>thi';
  assert.deepEqual(send(one + two + cut), { out: one + two, count: Buffer.byteLength(one + two) });
  assert.deepEqual(send(cut), { out: '', count: 0 });
});

test('the sender drops an event a killed engine left unfinished', () => {
  const cut = '<event stanza="a"><data>thi';
  const whole = '<event stanza="a"><data>this</data></event>\n';
  assert.deepEqual(send(cut + whole), { out: whole, count: cut.length + whole.length });
});

// A forwarder's home with an indexer the input script sees as connected until drop() is called.
async function forwarder(disk = tmpdir()) {
  const home = mkdtempSync(join(tmpdir(), 'tenx-home-'));
  const logs = join(home, 'var', 'log', 'splunk');
  const ckpt = join(mkdtempSync(join(disk, 'tenx-ckpt-')), 'ckpt');
  mkdirSync(logs, { recursive: true });
  mkdirSync(ckpt);
  const accepted = [];
  const server = createServer((c) => { c.on('error', () => {}); accepted.push(c); });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  let client;
  const dial = () => new Promise((resolve) => { client = connect(port, '127.0.0.1', resolve); client.on('error', () => {}); });
  const drop = () => { client.destroy(); for (const c of accepted) c.destroy(); };
  await dial();
  writeFileSync(join(logs, 'splunkd_stderr.log'), '');
  writeFileSync(join(logs, 'splunkd.log'), [
    '12-22-2026 02:16:10.000 +0000 INFO  TcpOutputProc [1 parsing] - tcpout group idx using Auto load balanced forwarding',
    `12-22-2026 02:16:11.000 +0000 INFO  AutoLoadBalancedConnectionStrategy [1 TcpOutEloop] - Connected to idx=127.0.0.1:${port}:0`,
  ].join('\n') + '\n');
  // The stand-in writes numbered events, goes on from the last number and pauses at the limit. It
  // stops between two events, so that its number and its events agree.
  const numbered = (pad = 0) => `trap 'stop=1' TERM; limit=$(sed -n 's/^limit=//p' "$settings")
n=$(cat "$d/n" 2>/dev/null || echo 0); pad=$(head -c ${pad || 1} /dev/zero | tr '\\0' 0)
while [ -z "$stop" ]; do
[ "$(cat "$d"/spool/events* 2>/dev/null | wc -c)" -ge "$limit" ] && { sleep 0.1; continue; }
n=$((n + 1)); echo "$n" > "$d/n"
echo "<event stanza=\\"a\\"><data>$n $pad</data></event>" >> "$d/spool/events"; sleep 0.05; done
`;
  const start = async (ms, settings = {}, script = numbered(), source = { path: '/var/log/a.log' }, others = {}, env = {}) => {
    const paths = script === null ? {} : standIn(home, script);
    const child = spawn('/bin/sh', [join(bin, 'tenx_pipe.sh')],
      { env: { ...process.env, TZ: 'America/New_York', SPLUNK_HOME: home, ...env }, stdio: ['pipe', 'pipe', 'pipe'] });
    let out = '', err = '';
    child.stdout.on('data', (d) => { out += d; });
    child.stderr.on('data', (d) => { err += d; });
    const closed = new Promise((resolve) => child.on('close', resolve));
    child.stdin.on('error', () => {});
    child.stdin.end(input(ckpt, { templates: { ...TEMPLATES, ...paths, ...settings }, a: source, ...others }));
    await wait(ms);
    return {
      numbers: () => [...out.matchAll(/<data>(\d+) /g)].map((m) => Number(m[1])),
      out: () => out,
      err: () => err,
      child, closed,
      stop: async () => { child.kill('SIGTERM'); await closed; },
    };
  };
  const spool = join(ckpt, 'a', 'spool');
  const held = () => readdirSync(spool).filter((n) => /^events(\.|$)/.test(n))
    .reduce((sum, n) => sum + statSync(join(spool, n)).size, 0);
  const log = (text) => appendFileSync(join(logs, 'splunkd.log'), text + '\n');
  // The state names the splunkd that wrote it. All runs here have the same parent, so this gives the
  // state of the last run to another splunkd.
  const earlier = () => {
    for (const file of [join(ckpt, '.run'), join(spool, 'closed')]) {
      if (existsSync(file)) writeFileSync(file, readFileSync(file, 'utf8').replace(/^\S+/, 'earlier'));
    }
  };
  return { home, ckpt, logs, spool, held, numbered, start, drop, log, earlier, port, reconnect: dial, close: () => { drop(); server.close(); } };
}
const run = (from, to) => Array.from({ length: to - from + 1 }, (_, i) => from + i);

test('events wait in the spool while no indexer is connected', { skip: !linux }, async () => {
  const f = await forwarder();
  const p = await f.start(3000);
  assert.ok(p.numbers().length > 10);
  f.drop();
  await wait(1500);
  const held = p.numbers().length;
  await wait(1500);
  assert.equal(p.numbers().length, held);
  await f.reconnect();
  await wait(2500);
  const all = p.numbers();
  await p.stop();
  f.close();
  assert.ok(all.length > held);
  assert.deepEqual(all, run(1, all.length));
});

test('events wait in the spool until the first connection to an indexer', { skip: !linux }, async () => {
  const f = await forwarder();
  f.drop();
  const log = join(f.logs, 'splunkd.log');
  const [group, connected] = readFileSync(log, 'utf8').trim().split('\n');
  writeFileSync(log, `${group}\n12-22-2026 02:16:10.000 +0000 INFO  TcpOutputProc [1 parsing] - _isHttpOutConfigured=NOT_CONFIGURED\n`);
  const p = await f.start(18000);
  assert.deepEqual(p.numbers(), []);
  await f.reconnect();
  appendFileSync(log, connected + '\n');
  await wait(6000);
  const all = p.numbers();
  await p.stop();
  f.close();
  assert.ok(all.length > 40, `${all.length} events`);
  assert.deepEqual(all, run(1, all.length));
});

test('a restart with the indexer connected sends each event once', { skip: !linux }, async () => {
  const f = await forwarder();
  const p = await f.start(3000);
  await p.stop();
  const q = await f.start(3000);
  await q.stop();
  f.close();
  const all = [...p.numbers(), ...q.numbers()];
  assert.ok(q.numbers().length > 10);
  assert.deepEqual(all, run(1, all.length));
});

test('a restart without a connection sends the last seconds of events again', { skip: !linux }, async () => {
  const f = await forwarder();
  const p = await f.start(5000, { replay: '2' });
  f.drop();
  await wait(1500);
  await p.stop();
  const last = p.numbers().at(-1);
  f.earlier();
  await f.reconnect();
  const q = await f.start(3000, { replay: '2' });
  await q.stop();
  f.close();
  const again = q.numbers();
  assert.ok(again[0] > 1 && again[0] < last, `starts at ${again[0]}, the first run ended at ${last}`);
  assert.ok(again.at(-1) > last);
  assert.deepEqual(again, run(again[0], again.at(-1)));
});

test('a full spool drops nothing', { skip: !linux }, async () => {
  const f = await forwarder();
  f.drop();
  const MB = 1024 * 1024;
  const { held } = f;
  const p = await f.start(0, { buffer_limit: '32M' }, f.numbered(MB));
  for (let i = 0; i < 300 && !(existsSync(f.spool) && held() >= 32 * MB); i++) await wait(100);
  await wait(11000);
  assert.ok(held() >= 32 * MB && held() < 34 * MB, `the spool holds ${held()} bytes`);
  assert.deepEqual(p.numbers(), []);
  await f.reconnect();
  for (let i = 0; i < 300 && p.numbers().length < 40; i++) await wait(100);
  const all = p.numbers();
  await p.stop();
  f.close();
  assert.ok(all.length >= 40, `${all.length} events`);
  assert.deepEqual(all, run(1, all.length));
});

test('finished pieces are sent while the engine waits at the limit with no current piece', { skip: !linux }, async () => {
  const f = await forwarder();
  mkdirSync(f.spool, { recursive: true });
  for (const n of [1, 2, 3]) writeFileSync(join(f.spool, `events.${n}`), `<event stanza="a"><data>${n} </data></event>\n`);
  writeFileSync(join(f.spool, 'sent'), '0 1 0 .\n');
  const p = await f.start(4000, {}, 'exec sleep 60\n');
  await p.stop();
  f.close();
  assert.deepEqual(p.numbers(), [1, 2, 3]);
});

test('a cut event at the end of a finished piece does not hold the next piece', { skip: !linux }, async () => {
  const f = await forwarder();
  const p = await f.start(3000, {}, `e() { echo "<event stanza=\\"a\\"><data>$1 </data></event>"; }
s=$d/spool
{ e 1; printf '<event stanza="a"><data>9 c'; } > "$s/events"
sleep 1
mv "$s/events" "$s/events.1"
exit 1
`);
  await p.stop();
  assert.deepEqual(p.numbers(), [1]);
  const q = await f.start(3000, {}, `echo "<event stanza=\\"a\\"><data>2 </data></event>" >> "$d/spool/events"
exec sleep 60
`);
  await q.stop();
  f.close();
  assert.deepEqual(q.numbers(), [2]);
});

test('an engine left by an earlier start is stopped before a new one starts', { skip: !linux }, async () => {
  const f = await forwarder();
  mkdirSync(join(f.ckpt, 'a'));
  const left = spawn('/bin/sh', ['-c', 'while :; do sleep 0.1; done', 'tenx', 'splunkUFSettings', join(f.ckpt, 'a', 'engine.conf')], { stdio: 'ignore' });
  const other = spawn('/bin/sh', ['-c', 'while :; do sleep 0.1; done', 'tenx'], { stdio: 'ignore' });
  const gone = new Promise((resolve) => left.on('exit', () => resolve(true)));
  const p = await f.start(3000);
  assert.equal(await Promise.race([gone, wait(5000).then(() => false)]), true);
  await p.stop();
  assert.match(p.err(), /stopping the engine \d+ left by an earlier start/);
  const q = await f.start(2000);
  await q.stop();
  f.close();
  assert.equal(other.exitCode ?? other.signalCode, null);
  other.kill('SIGKILL');
});

test('a stop lets the engine write what it has read, and ends one that does not stop', { skip: !linux }, async () => {
  const f = await forwarder();
  const p = await f.start(2000, {}, `trap 'echo "<event stanza=\\"a\\"><data>1 </data></event>" >> "$d/spool/events"; exit 0' TERM
while :; do sleep 0.1; done
`);
  await p.stop();
  assert.deepEqual(p.numbers(), []);
  const q = await f.start(2000, {}, `trap '' TERM
while :; do sleep 0.1; done
`);
  const pid = Number(readFileSync(join(f.ckpt, 'a', 'pid'), 'utf8'));
  await q.stop();
  f.close();
  assert.deepEqual(q.numbers(), [1]);
  assert.ok(!existsSync(`/proc/${pid}`));
});

// The numbers of one stanza's events, in the order they came.
const numbersOf = (out, stanza) => [...out.matchAll(new RegExp(`<event stanza="${stanza}"><data>(\\d+) `, 'g'))].map((m) => Number(m[1]));

test('an engine that ends is started again, and the other goes on', { skip: !linux }, async () => {
  const f = await forwarder();
  const script = `s=$(basename "$d"); echo $$ >> "$d/starts"
n=$(cat "$d/n" 2>/dev/null || echo 0)
while :; do n=$((n + 1)); echo "$n" > "$d/n"
echo "<event stanza=\\"$s\\"><data>$n </data></event>" >> "$d/spool/events"
[ "$s $n" = "a 20" ] && exit 1
sleep 0.05; done
`;
  const p = await f.start(8000, {}, script, { path: '/var/log/a.log' }, { b: { path: '/var/log/b.log' } });
  assert.deepEqual(numbersOf(p.out(), 'a'), run(1, 20));
  const b = numbersOf(p.out(), 'b').length;
  assert.ok(b > 40, `${b} events`);
  assert.match(p.err(), /\[tenx_pipe:\/\/a\] the engine ended; it starts again in 10 seconds/);
  await wait(8000);
  await p.stop();
  f.close();
  const [a2, b2] = ['a', 'b'].map((s) => numbersOf(p.out(), s));
  assert.ok(a2.length > 40, `${a2.length} events`);
  assert.deepEqual(a2, run(1, a2.length));
  assert.ok(b2.length > b + 40);
  assert.deepEqual(b2, run(1, b2.length));
  const starts = (s) => readFileSync(join(f.ckpt, s, 'starts'), 'utf8').trim().split('\n');
  assert.equal(starts('a').length, 2);
  assert.equal(starts('b').length, 1);
  for (const pid of [...starts('a'), ...starts('b')]) assert.ok(!existsSync(`/proc/${pid}`));
});

const event = (n, pad = '') => `<event stanza="a"><data>${n} ${pad}</data></event>\n`;
const events = (from, to, pad) => run(from, to).map((n) => event(n, pad)).join('');
// A stand-in that writes nothing: the test writes the spool.
const QUIET = 'exec sleep 600\n';

test('pieces whose place in the spool is not known are all sent, in their order', { skip: !linux }, async () => {
  for (const sent of [null, '', '12 9', '7 2 3 .12 1 0 .\n']) {
    const f = await forwarder();
    mkdirSync(f.spool, { recursive: true });
    for (const n of [1, 2, 3]) writeFileSync(join(f.spool, `events.${n}`), event(n));
    writeFileSync(join(f.spool, 'events'), event(4));
    writeFileSync(join(f.spool, 'seq'), '');
    if (sent !== null) writeFileSync(join(f.spool, 'sent'), sent);
    const p = await f.start(5000, {}, QUIET);
    await p.stop();
    f.close();
    assert.deepEqual(p.numbers(), [1, 2, 3, 4], JSON.stringify(sent));
  }
});

test('a place beyond the end of its piece does not skip events', { skip: !linux }, async () => {
  const f = await forwarder();
  mkdirSync(f.spool, { recursive: true });
  writeFileSync(join(f.spool, 'events'), event(1));
  writeFileSync(join(f.spool, 'sent'), '0 1 5000 .\n');
  const p = await f.start(3000, {}, QUIET);
  await p.stop();
  f.close();
  assert.deepEqual(p.numbers(), [1]);
});

// The commands of this host but for those in `without`, and the scripts in `own`.
function commands(without, own = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'tenx-bin-'));
  for (const from of ['/usr/bin', '/bin']) {
    for (const name of readdirSync(from)) {
      if (!without.includes(name) && !(name in own) && !existsSync(join(dir, name))) {
        try { symlinkSync(join(from, name), join(dir, name)); } catch { /* a dangling link is there */ }
      }
    }
  }
  for (const [name, script] of Object.entries(own)) {
    writeFileSync(join(dir, name), `#!/bin/sh\n${script}\n`);
    chmodSync(join(dir, name), 0o755);
  }
  return { PATH: dir };
}

test('a copy that returns no count is told apart from one with no whole event', { skip: !linux }, async () => {
  const f = await forwarder();
  const broken = join(f.ckpt, 'broken');
  writeFileSync(broken, '');
  const env = commands([], { awk: `case "$*" in *tenx_send.awk*) [ -e "${broken}" ] && exit 1 ;; esac\nexec /usr/bin/awk "$@"` });
  mkdirSync(f.spool, { recursive: true });
  writeFileSync(join(f.spool, 'events'), events(1, 10));
  const p = await f.start(3000, {}, QUIET, undefined, {}, env);
  assert.deepEqual(p.numbers(), []);
  assert.match(p.err(), /a copy to the forwarder failed and is tried again/);
  rmSync(broken);
  await wait(2000);
  await p.stop();
  f.close();
  assert.deepEqual(p.numbers(), run(1, 10));
});

const small = process.env.TENX_PIPE_SMALL;
const fullDisk = { skip: !linux || !small };
const filler = small && join(small, 'filler');
function fill() {
  const fd = openSync(filler, 'a');
  for (const size of [65536, 4096, 1]) {
    try { for (;;) writeSync(fd, Buffer.alloc(size)); } catch (e) { assert.equal(e.code, 'ENOSPC'); }
  }
  closeSync(fd);
}
const free = () => rmSync(filler, { force: true });
async function smallForwarder() {
  for (const name of readdirSync(small)) rmSync(join(small, name), { recursive: true, force: true });
  const f = await forwarder(small);
  mkdirSync(f.spool, { recursive: true });
  return f;
}

test('on a full disk each event is sent once', fullDisk, async () => {
  const f = await smallForwarder();
  const spool = join(f.spool, 'events');
  f.drop();
  const p = await f.start(3000, {}, QUIET);
  writeFileSync(spool, events(1, 40));
  fill();
  // Takes the space of each file the input replaces.
  const full = spawn(process.execPath, ['-e',
    `const fs = require('fs'), fd = fs.openSync(${JSON.stringify(filler)}, 'a'), b = Buffer.alloc(4096);
    for (;;) try { fs.writeSync(fd, b); } catch {}`], { stdio: 'ignore' });
  await wait(500);
  await f.reconnect();
  await wait(5000);
  full.kill('SIGKILL');
  assert.deepEqual(p.numbers(), run(1, 40));
  free();
  await wait(12000);
  await p.stop();
  appendFileSync(spool, events(41, 50));
  const q = await f.start(3000, {}, QUIET);
  await q.stop();
  f.close();
  assert.deepEqual(q.numbers(), run(41, 50));
});

test('a full disk during an outage does not let events through, and the place of the outage is kept later', fullDisk, async () => {
  const f = await smallForwarder();
  const spool = join(f.spool, 'events');
  writeFileSync(spool, events(1, 10));
  const p = await f.start(3000, {}, QUIET);
  assert.deepEqual(p.numbers(), run(1, 10));
  fill();
  f.drop();
  await wait(3000);
  appendFileSync(spool, events(11, 20));
  await wait(4000);
  assert.deepEqual(p.numbers(), run(1, 10));
  free();
  await wait(2000);
  assert.match(readFileSync(join(f.spool, 'closed'), 'utf8'), /^\S+ 1 \d+\n$/);
  await p.stop();
  await f.reconnect();
  const q = await f.start(3000, {}, QUIET);
  await q.stop();
  f.close();
  assert.equal(q.numbers().at(-1), 20);
  assert.deepEqual(q.numbers(), run(q.numbers()[0], 20));
  assert.ok(q.numbers()[0] <= 11);
});

test('the place to replay from outlasts a start on a full disk', fullDisk, async () => {
  const f = await smallForwarder();
  f.drop();
  writeFileSync(join(f.spool, 'events'), events(1, 20));
  const p = await f.start(2000, {}, QUIET);
  await p.stop();
  const closed = join(f.spool, 'closed');
  writeFileSync(join(f.spool, 'sent'), `0 1 ${events(1, 15).length} .\n`);
  writeFileSync(closed, `earlier 1 ${events(1, 5).length}\n`);
  fill();
  const q = await f.start(3000, {}, QUIET);
  q.child.kill('SIGKILL');
  await q.closed;
  assert.match(readFileSync(closed, 'utf8'), /^earlier 1 /);
  free();
  await f.reconnect();
  const r = await f.start(3000, {}, QUIET);
  await r.stop();
  f.close();
  assert.deepEqual(r.numbers(), run(6, 20));
});

const START = '12-22-2026 02:16:09.000 +0000 INFO  ServerConfig [1 MainThread] - Splunkd starting (build 1).';
const END = '12-22-2026 02:20:00.000 +0000 INFO  Shutdown [2 Shutdown] - Shutdown complete in 3.9 seconds';
const TWICE = '12-22-2026 02:19:59.000 +0000 WARN  TcpOutputProc [2 Shutdown] - Forcing TcpOutputGroups to shutdown after timeout';

test('the last seconds of events are sent again after a splunkd that did not shut down', { skip: !linux }, async () => {
  for (const [ending, again] of [[[], true], [[END], false], [[TWICE, END], true]]) {
    const f = await forwarder();
    const log = join(f.logs, 'splunkd.log');
    writeFileSync(log, START + '\n' + readFileSync(log, 'utf8'));
    const p = await f.start(6000, { replay: '2' });
    await p.stop();
    const last = p.numbers().at(-1);
    for (const line of ending) f.log(line);
    f.log(START.replace('02:16', '02:30'));
    f.log(`12-22-2026 02:30:11.000 +0000 INFO  AutoLoadBalancedConnectionStrategy [1 TcpOutEloop] - Connected to idx=127.0.0.1:${f.port}:0`);
    f.earlier();
    const q = await f.start(3000, { replay: '2' });
    await q.stop();
    f.close();
    const seen = q.numbers();
    assert.deepEqual(seen, run(seen[0], seen.at(-1)));
    if (again) assert.ok(seen[0] > 1 && seen[0] <= last, `starts at ${seen[0]}, the first run ended at ${last}`);
    else assert.equal(seen[0], last + 1);
  }
});

test('a block splunkd was reading as it shut down is sent again', { skip: !linux }, async () => {
  const f = await forwarder();
  mkdirSync(f.spool, { recursive: true });
  const spool = join(f.spool, 'events');
  writeFileSync(spool, '');
  const p = await f.start(2000, {}, QUIET);
  p.child.stdout.pause();
  appendFileSync(spool, events(1, 200, 'x'.repeat(5000)));
  await wait(2000);
  f.log('12-22-2026 02:20:00.000 +0000 INFO  Shutdown [6012 Shutdown] - Shutting down splunkd');
  await wait(1000);
  p.child.stdout.resume();
  await wait(1000);
  await p.stop();
  f.log(START);
  const q = await f.start(4000, {}, QUIET);
  await q.stop();
  f.close();
  // The pipe can take the whole first block before the shutdown. That block then counts as sent.
  const sent = p.numbers(), again = q.numbers();
  assert.deepEqual(sent, run(1, sent.length));
  assert.deepEqual(again, run(again[0], 200));
  assert.ok(sent.length >= again[0], `${sent.length} events before the shutdown, then from ${again[0]}`);
});

const lockFiles = (ckpt) => readdirSync(ckpt).filter((name) => name.includes('pid:['));

test('a second instance ends and leaves the first one alone', { skip: !linux, timeout: 90000 }, async () => {
  const f = await forwarder();
  const p = await f.start(2000);
  const q = await f.start(0);
  await q.closed;
  assert.equal(q.child.exitCode, 1);
  assert.match(q.err(), /another instance of this input runs/);
  assert.deepEqual(q.numbers(), []);
  assert.deepEqual(lockFiles(f.ckpt), [readlinkSync(join(f.ckpt, '.lock'))]);
  const seen = p.numbers().length;
  await wait(1500);
  assert.ok(p.numbers().length > seen);
  await p.stop();
  f.close();
  assert.deepEqual(p.numbers(), run(1, p.numbers().length));
});

test('the input refuses a host without its commands, and root', { skip: !linux }, async () => {
  const f = await forwarder();
  const ends = async (env) => {
    const p = await f.start(0, {}, QUIET, undefined, {}, env);
    await p.closed;
    assert.equal(p.child.exitCode, 1);
    assert.ok(!existsSync(f.spool));
    return p.err();
  };
  assert.match(await ends(commands(['ln', 'mktemp'])), /lacks commands the input needs: ln mktemp\n/);
  assert.match(await ends(commands([], { tail: 'exit 1' })), /needs the tail of GNU coreutils/);
  assert.match(await ends(commands([], { id: 'echo 0' })), /does not run as root/);
  f.close();
});

test('an input that cannot start ends the engines it started', { skip: !linux, timeout: 30000 }, async () => {
  const f = await forwarder();
  writeFileSync(join(f.ckpt, 'b'), 'a file in the place of the folder');
  const p = await f.start(0, {}, 'while :; do sleep 0.1; done\n', undefined, { b: { path: '/var/log/b.log' } }, commands(['setpriv']));
  await p.closed;
  f.close();
  assert.equal(p.child.exitCode, 1);
  assert.match(p.err(), /cannot create /);
  const pid = join(f.ckpt, 'a', 'pid');
  assert.ok(!existsSync(pid) || !existsSync(`/proc/${readFileSync(pid, 'utf8').trim()}`));
  const left = readdirSync('/proc').filter((n) => /^\d+$/.test(n)).filter((n) => {
    try { return readFileSync(`/proc/${n}/cmdline`, 'utf8').includes(`splunkUFSettings\0${f.ckpt}/`); } catch { return false; }
  });
  assert.deepEqual(left, []);
});

test('an engine in another PID namespace is left alone', { skip: !linux }, async () => {
  const f = await forwarder();
  const other = spawn('/bin/sh', ['-c', 'while :; do sleep 0.1; done', 'tenx', 'splunkUFSettings', join(f.ckpt, 'a', 'engine.conf')], { stdio: 'ignore' });
  const env = commands([], { readlink: `[ "$1" = /proc/${other.pid}/ns/pid ] && { echo 'pid:[1]'; exit; }\nexec /usr/bin/readlink "$@"` });
  const p = await f.start(3000, {}, undefined, undefined, {}, env);
  await p.stop();
  f.close();
  assert.equal(other.exitCode ?? other.signalCode, null);
  other.kill('SIGKILL');
  assert.ok(p.numbers().length > 10, p.err());
});

test('the lock of an instance that is gone is taken over', { skip: !linux }, async () => {
  const [start, ns] = [readFileSync('/proc/self/stat', 'utf8').split(' ')[21], readlinkSync('/proc/self/ns/pid')];
  for (const owner of [`${process.pid} 1 ${ns}`, `${process.pid} ${start} pid:[1]`, `4194305 ${start} ${ns}`]) {
    const f = await forwarder();
    symlinkSync(owner, join(f.ckpt, '.lock'));
    writeFileSync(join(f.ckpt, owner), '');
    const p = await f.start(3000);
    await p.stop();
    f.close();
    assert.ok(p.numbers().length > 10, owner + p.err());
    assert.deepEqual(lockFiles(f.ckpt), [readlinkSync(join(f.ckpt, '.lock'))]);
    assert.ok(!existsSync(join(f.ckpt, owner)));
  }
});

test('the lock points at a file while the input runs and after it ended', { skip: !linux }, async () => {
  const f = await forwarder();
  const lock = () => statSync(join(f.ckpt, '.lock')).size;
  let before;
  for (const signal of ['SIGTERM', 'SIGKILL', 'SIGTERM']) {
    const p = await f.start(3000);
    const owner = readlinkSync(join(f.ckpt, '.lock'));
    assert.notEqual(owner, before);
    assert.deepEqual([lock(), lockFiles(f.ckpt)], [0, [owner]]);
    p.child.kill(signal);
    await p.closed;
    assert.deepEqual([lock(), lockFiles(f.ckpt)], [0, [owner]]);
    assert.ok(p.numbers().length > 10, p.err());
    before = owner;
  }
  f.close();
});

test('a lock whose link names a path removes nothing outside the folder', { skip: !linux }, async () => {
  const f = await forwarder();
  const outside = join(f.ckpt, '..', 'outside');
  writeFileSync(outside, '');
  symlinkSync('../outside', join(f.ckpt, '.lock'));
  const p = await f.start(3000);
  await p.stop();
  f.close();
  assert.ok(p.numbers().length > 10, p.err());
  assert.ok(existsSync(outside));
});

test('the addresses of the indexers outlast their lines in splunkd.log', { skip: !linux }, async () => {
  const f = await forwarder();
  const p = await f.start(9000);
  await wait(5000);
  await p.stop();
  writeFileSync(join(f.logs, 'splunkd.log'), 'a later line\n');
  const q = await f.start(4000);
  await q.stop();
  f.close();
  assert.ok(q.numbers().length > 10);
});

test('a gate that stays closed is reported', { skip: !linux }, async () => {
  const f = await forwarder();
  f.drop();
  const p = await f.start(110000, {}, QUIET);
  assert.doesNotMatch(p.err(), /no working connection/);
  await wait(20000);
  await p.stop();
  f.close();
  assert.match(p.err(), new RegExp(`no working connection to an indexer for 2 minutes.*127\\.0\\.0\\.1:${f.port}`));
});

test('the engine gets the read limit of its stanza', { skip: !linux }, async () => {
  const f = await forwarder();
  const p = await f.start(1000, {}, QUIET, { path: '/var/log/a.log', read_limit: '20M' });
  await p.stop();
  f.close();
  assert.match(readFileSync(join(f.ckpt, 'a', 'args'), 'utf8'), / forwarderInputBytesLimit 20971520B /);
});

test('an indexer splunkd logs in brackets is found', { skip: !linux }, async () => {
  const f = await forwarder();
  const log = join(f.logs, 'splunkd.log');
  writeFileSync(log, readFileSync(log, 'utf8').replace('idx=127.0.0.1:', 'idx=[::ffff:127.0.0.1]:'));
  const p = await f.start(3000);
  await p.stop();
  f.close();
  assert.ok(p.numbers().length > 10);
});

test('events pass without an indexer only when splunkd.log shows that none is set', { skip: !linux }, async () => {
  for (const line of [START, 'no line of splunkd']) {
    const f = await forwarder();
    f.drop();
    writeFileSync(join(f.logs, 'splunkd.log'), line + '\n');
    const p = await f.start(8000);
    assert.deepEqual(p.numbers(), []);
    await wait(16000);
    await p.stop();
    f.close();
    if (line === START) {
      assert.ok(p.numbers().length > 40, `${p.numbers().length} events`);
    } else {
      assert.deepEqual(p.numbers(), []);
      assert.match(p.err(), /does not show where the forwarder sends/);
    }
  }
});

// The answers of splunk btool, with the rules `rules` named in props.conf, the first one's port being `port`.
function btool(home, port, rules = ['tenx_compact']) {
  mkdirSync(join(home, 'bin'), { recursive: true });
  writeFileSync(join(home, 'bin', 'splunk'), `#!/bin/sh
case "$*" in
"btool props list") echo "[app:one]"; echo "TRANSFORMS-x = other_tenx_compact"; ${port ? rules.map((rule) => `echo "TRANSFORMS-zzz_tenx = first, ${rule}"`).join('; ') : ':'} ;;
"btool outputs list rfs:tenx") ${rules.map((rule, i) => `echo "[rfs:${rule.replace('_compact', '')}]"; echo "remote.s3.endpoint = http://127.0.0.1:${port + i}"`).join('; ')} ;;
esac
`);
  chmodSync(join(home, 'bin', 'splunk'), 0o755);
}
const OFF = { path: '/var/log/a.log', disabled: '1' };

test('with no source the input waits and starts no engine', { skip: !linux }, async () => {
  const f = await forwarder();
  btool(f.home, 0);
  const p = await f.start(2000, {}, undefined, OFF, { routed: { disabled: '0' } });
  assert.equal(p.child.exitCode, null);
  assert.match(p.err(), /no props\.conf names a rule tenx_compact/);
  assert.ok(!existsSync(join(f.ckpt, 'routed')));
  await p.stop();
  f.close();
});

test('once no sourcetype is routed the waiting events are sent and their folder goes', { skip: !linux }, async () => {
  const f = await forwarder();
  const routed = { routed: { disabled: '0' } };
  btool(f.home, 9710);
  const p = await f.start(3000, { replay: '1' }, undefined, OFF, routed);
  assert.match(readFileSync(join(f.ckpt, 'routed', 'engine.conf'), 'utf8'), /^port=9710$/m);
  f.drop();
  await wait(2000);
  await p.stop();
  const written = Number(readFileSync(join(f.ckpt, 'routed', 'n'), 'utf8'));
  btool(f.home, 0);
  await f.reconnect();
  const q = await f.start(0, { replay: '1' }, undefined, OFF, routed);
  for (let i = 0; i < 150 && existsSync(join(f.ckpt, 'routed')); i++) await wait(100);
  assert.ok(!existsSync(join(f.ckpt, 'routed')), q.err());
  assert.deepEqual([...new Set([...p.numbers(), ...q.numbers()])].sort((x, y) => x - y), run(1, written));
  await q.stop();
  assert.ok(!existsSync(f.ckpt), 'the folder of the input is left');
  f.close();
});

test('two rules have an engine each, and one that is taken out goes alone', { skip: !linux }, async () => {
  const f = await forwarder();
  const routed = { routed: { disabled: '0' } };
  const conf = (name) => readFileSync(join(f.ckpt, name, 'engine.conf'), 'utf8');
  btool(f.home, 9718, ['tenx_compact_windows_security_xml', 'tenx_compact_sysmon']);
  const p = await f.start(3000, { replay: '1' }, undefined, OFF, routed);
  assert.match(conf('routed_windows_security_xml'), /^port=9718$/m);
  assert.match(conf('routed_sysmon'), /^port=9719$/m);
  assert.ok(!existsSync(join(f.ckpt, 'routed')));
  await p.stop();
  btool(f.home, 9718, ['tenx_compact_windows_security_xml']);
  const q = await f.start(0, { replay: '1' }, undefined, OFF, routed);
  for (let i = 0; i < 150 && existsSync(join(f.ckpt, 'routed_sysmon')); i++) await wait(100);
  assert.ok(!existsSync(join(f.ckpt, 'routed_sysmon')), q.err());
  assert.ok(existsSync(join(f.ckpt, 'routed_windows_security_xml')));
  await q.stop();
  f.close();
});

test('build-addon.sh names the archive by version and host, and fails when a file cannot be read', () => {
  const dir = mkdtempSync(join(tmpdir(), 'tenx-build-'));
  const source = join(here, '..', 'pipelines', 'run', 'modules', 'input', 'forwarder', 'splunkUF', 'addon');
  for (const d of ['config', 'modules', 'symbols']) mkdirSync(join(dir, 'engine', d), { recursive: true });
  writeFileSync(join(dir, 'engine', 'config', 'a.yaml'), 'a\n');
  mkdirSync(join(dir, 'engine', 'config', 'data', 'templates'), { recursive: true });
  writeFileSync(join(dir, 'engine', 'config', 'data', 'templates', '.gitignore'), 'a\n');
  writeFileSync(join(dir, 'engine', 'symbols', 'a.10x.tar'), 'a\n');
  writeFileSync(join(dir, 'engine', 'LICENSE'), 'a\n');
  const elf = Buffer.alloc(64);
  Buffer.from('7f454c46020101', 'hex').copy(elf);
  elf[16] = 2;
  const build = (machine, out) => {
    elf[18] = machine;
    writeFileSync(join(dir, 'tenx'), elf);
    return spawnSync('/bin/sh', [join(source, 'build-addon.sh'), join(dir, 'engine'), join(dir, 'tenx'), join(dir, out)], { encoding: 'utf8' });
  };
  const version = /^version = (\S+)$/m.exec(readFileSync(join(source, 'TA-tenx-pipe', 'default', 'app.conf'), 'utf8'))[1];
  for (const [machine, name] of [[0x3e, 'x86_64'], [0xb7, 'aarch64']]) {
    const r = build(machine, name);
    assert.equal(r.status, 0, r.stderr);
    const archive = join(dir, name, `TA-tenx-pipe-${version}-linux-${name}.tar.gz`);
    const list = spawnSync('tar', ['-tzf', archive], { encoding: 'utf8' }).stdout.split('\n');
    for (const f of ['bin/tenx_pipe.sh', `linux_${name}/bin/tenx`, 'LICENSE', `linux_${name}/LICENSE-engine`, 'engine/config/a.yaml', 'engine/symbols/a.10x.tar']) {
      assert.ok(list.includes(`TA-tenx-pipe/${f}`), f);
    }
    assert.ok(list.some((f) => /\/data\/templates\/./.test(f)), 'a folder is empty');
    assert.ok(!list.some((f) => f.endsWith('copy.tar') || /\/\./.test(f)));
  }
  assert.notEqual(build(0x28, 'arm').status, 0);
  chmodSync(join(dir, 'engine', 'config', 'a.yaml'), 0);
  assert.notEqual(build(0x3e, 'unreadable').status, 0);
});

const { TENX_PIPE_ENGINE } = process.env;
// The setting that names the engine, empty for the one inside the add-on.
const ENGINE = TENX_PIPE_ENGINE ? { engine: TENX_PIPE_ENGINE } : {};

// Runs the engine on app.log, which write() extends by numbered lines.
async function withEngine() {
  const f = await forwarder();
  const log = join(f.ckpt, 'app.log');
  let out = '', err = '', last = 0;
  let fd = openSync(log, 'a');
  const write = async (count, pause = 50) => {
    for (const to = last + count; last < to;) {
      last++;
      writeSync(fd, `2026-12-24 10:00:00 INFO order service accepted request seq=${1000000 + last} from client\n`);
      if (pause && last % 20 === 0) await wait(pause);
    }
  };
  const events = () => out.split('</event>\n').filter((e) => e.includes('stanza="tenx_pipe://a"'));
  const start = async (settings = {}) => {
    const before = out;
    const p = await f.start(0, { ...ENGINE, ...settings }, null, { path: log, start: 'head' });
    const read = () => { out = before + p.out(); err = p.err(); };
    return {
      // Waits until `count` events are out, and a little longer for events sent twice.
      reach: async (count) => {
        for (let i = 0; i < 1200 && events().length < count; i++) { await wait(100); read(); }
        await wait(2000);
        read();
      },
      stop: async () => { await p.stop(); read(); },
    };
  };
  return {
    start, write, drop: f.drop, reconnect: f.reconnect, held: f.held,
    rename: () => renameSync(log, log + '.1'),
    reopen: () => { closeSync(fd); fd = openSync(log, 'a'); },
    check: () => {
      f.close();
      const found = events().map((e) => Number(/<data>[^]*\b(1\d{6})\b[^]*<\/data>/.exec(e)?.[1]) - 1000000);
      assert.deepEqual(found.sort((x, y) => x - y), run(1, last), err);
      for (const e of events()) assert.match(e, /<host>app1<\/host><source>[^<]*\/app\.log[.1]*<\/source>/);
      assert.match(out, /<event stanza="tenx_pipe:\/\/templates">/);
    },
  };
}
const engineTest = { skip: !linux || !(TENX_PIPE_ENGINE || existsSync(join(addon, `linux_${process.arch === 'arm64' ? 'aarch64' : 'x86_64'}`, 'bin', 'tenx'))), timeout: 300000 };

test('the engine reads a growing file through a rotation, each line once', engineTest, async () => {
  const e = await withEngine();
  await e.write(100);
  const p = await e.start();
  await p.reach(100);
  await e.write(1000);
  e.rename();
  await e.write(100);
  e.reopen();
  await e.write(1000);
  await p.reach(2200);
  await p.stop();
  e.check();
});

test('the engine goes on after a restart, each line once', engineTest, async () => {
  const e = await withEngine();
  await e.write(100);
  const p = await e.start();
  await p.reach(100);
  await e.write(500);
  await p.stop();
  await e.write(100);
  e.rename();
  e.reopen();
  await e.write(100);
  const q = await e.start();
  await q.reach(800);
  await q.stop();
  e.check();
});

test('the engine waits at the limit of the spool and goes on, each line once', engineTest, async () => {
  const e = await withEngine();
  await e.write(100);
  const p = await e.start({ buffer_limit: '32M' });
  await p.reach(100);
  e.drop();
  await wait(1500);
  await e.write(250000, 0);
  const MB = 1024 * 1024;
  for (let i = 0; i < 900 && e.held() < 32 * MB; i++) await wait(100);
  await wait(3000);
  const size = e.held();
  await wait(3000);
  assert.ok(size >= 32 * MB && size <= 40 * MB, `the spool holds ${size} bytes`);
  assert.equal(e.held(), size);
  await e.reconnect();
  await p.reach(250100);
  await p.stop();
  e.check();
});

test('the engine takes the events splunkd sends to its port and puts their values beside the compact events', engineTest, async () => {
  const f = await forwarder();
  const free = createServer();
  await new Promise((resolve) => free.listen(0, '127.0.0.1', resolve));
  const { port } = free.address();
  await new Promise((resolve) => free.close(resolve));
  btool(f.home, port);
  const record = (n) => ({
    time: 1798170000 + n + 0.25, event: `2026-12-24 10:00:00 INFO order service accepted request seq=${1000000 + n} from client`,
    host: `web${n % 3}`, source: `/var/log/app${n % 2}.log`, sourcetype: 'app:one', index: `idx${n % 2}`,
  });
  const put = (from, to) => fetch(`http://127.0.0.1:${port}/tenx/events/${from}.ndjson`,
    { method: 'PUT', body: run(from, to).map((n) => JSON.stringify(record(n)) + '\n').join('') }).then((r) => r.status, () => 0);
  const send = async (from, to) => { while (await put(from, to) !== 200) await wait(200); };
  const p = await f.start(0, ENGINE, null, OFF, { routed: { disabled: '0' } });
  await send(1, 100);
  assert.equal(await put(1, 100), 200);
  const engine = readdirSync('/proc').find((n) => /^\d+$/.test(n) && existsSync(`/proc/${n}/cmdline`) &&
    readFileSync(`/proc/${n}/cmdline`, 'utf8').includes(`splunkUFSettings\0${join(f.ckpt, 'routed')}/`));
  process.kill(Number(engine), 'SIGKILL');
  await wait(200);
  assert.equal(await put(101, 150), 0);
  await send(101, 150);
  await send(151, 200);
  const events = () => p.out().split('</event>\n').filter((e) => e.includes('stanza="tenx_pipe://routed"'));
  for (let i = 0; i < 100 && events().length < 200; i++) await wait(100);
  await wait(2000);
  await p.stop();
  f.close();
  const unesc = (s) => s.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll('&amp;', '&');
  const seen = events().map((e) => {
    assert.match(e, /<source>tenx_pipe:\/\/routed<\/source>/);
    const back = JSON.parse(unesc(/<data>([^]*)<\/data>/.exec(e)[1]));
    const n = Number(/\b(1\d{6})\b/.exec(back.event)[1]) - 1000000;
    const { event, ...values } = record(n);
    assert.notEqual(back.event, event);
    const { event: compact, ...got } = back;
    assert.deepEqual(got, values);
    return n;
  });
  assert.deepEqual(seen.sort((x, y) => x - y), run(1, 200), p.err());
});

// Runs the engine on app.log with the settings of `source`. text() appends to the file, and
// events() and templates() return the data of the records that are out.
async function withSource(source) {
  const f = await forwarder();
  const log = join(f.ckpt, 'app.log');
  writeFileSync(log, '');
  let out = '', err = '';
  const data = (stanza) => [...out.matchAll(/<event stanza="tenx_pipe:\/\/(\w+)"[^>]*>[^]*?<data>([^]*?)<\/data><\/event>\n/g)]
    .filter((m) => m[1] === stanza)
    .map((m) => m[2].replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll('&amp;', '&'));
  return {
    text: (text) => appendFileSync(log, text),
    events: () => data('a'),
    templates: () => data('templates'),
    err: () => err,
    close: f.close,
    start: async () => {
      const before = out;
      const p = await f.start(0, ENGINE, null, { path: log, start: 'head', ...source });
      const read = () => { out = before + p.out(); err = p.err(); };
      return {
        reach: async (count) => {
          for (let i = 0; i < 600 && data('a').length < count; i++) { await wait(100); read(); }
          await wait(7000);
          read();
        },
        stop: async () => { await p.stop(); read(); },
      };
    },
  };
}

// An error with its stack trace. The first line holds 1000000 + n and the last one 2000000 + n.
const trace = (n) => `2026-12-24 10:00:00 ERROR order service failed seq=${1000000 + n}\n` +
  'java.lang.IllegalStateException: no stock left\n' +
  '\tat com.shop.Order.reserve(Order.java:41)\n' +
  '\tat com.shop.Order.submit(Order.java:12)\n' +
  `Caused by: java.io.IOException: closed ref=${2000000 + n}\n`;
const traces = (events) => events.map((e) => [...e.matchAll(/\b[12]0\d{5}\b/g)].map((m) => Number(m[0])));
const pairs = (count) => run(1, count).map((n) => [1000000 + n, 2000000 + n]);

test('event_start joins a stack trace to one event, the last of the file included', engineTest, async () => {
  const e = await withSource({ event_start: '^\\d{4}-' });
  e.text(run(1, 50).map(trace).join(''));
  const p = await e.start();
  await p.reach(50);
  assert.deepEqual(traces(e.events()), pairs(50), e.err());
  e.text(trace(51));
  await p.reach(51);
  assert.deepEqual(traces(e.events()), pairs(51), e.err());
  await p.stop();
  e.close();
  assert.ok(e.templates().some((t) => t.includes('Order.reserve') && t.includes('Caused by')));
  // The app writes a time that names no zone back as UTC, so the engine reads it as UTC on any host.
  assert.ok(e.events().every((event) => event.includes(`,${Date.UTC(2026, 11, 24, 10)},`)), e.events()[0]);
});

test('an event open when the input stops arrives once, whole, after the next start', engineTest, async () => {
  const e = await withSource({ event_start: '^\\d{4}-' });
  e.text(run(1, 20).map(trace).join(''));
  const p = await e.start();
  await p.reach(20);
  e.text(trace(21));
  await p.stop();
  const q = await e.start();
  await q.reach(21);
  await q.stop();
  e.close();
  assert.deepEqual(traces(e.events()), pairs(21), e.err());
});

const sysmon = (n) => "<Event xmlns='http://schemas.microsoft.com/win/2004/08/events/event'><System>" +
  "<Provider Name='Microsoft-Windows-Sysmon' Guid='{5770385f-c22a-43e0-bf4c-06f5698ffbd9}'/><EventID>1</EventID><Version>5</Version>" +
  '<Level>4</Level><Task>1</Task><Opcode>0</Opcode><Keywords>0x8000000000000000</Keywords>' +
  `<TimeCreated SystemTime='2026-12-24T10:00:00.${100000000 + n}Z'/><EventRecordID>${1000000 + n}</EventRecordID><Correlation/>` +
  "<Execution ProcessID='2244' ThreadID='3000'/><Channel>Microsoft-Windows-Sysmon/Operational</Channel>" +
  "<Computer>host1.example.com</Computer><Security UserID='S-1-5-18'/></System><EventData>" +
  `<Data Name='RuleName'>-</Data><Data Name='UtcTime'>2026-12-24 10:00:00.${100 + n}</Data>` +
  `<Data Name='ProcessGuid'>{b2796a13-0000-0000-0000-0000000${10000 + n}}</Data><Data Name='ProcessId'>${4000 + n}</Data>` +
  "<Data Name='Image'>C:\\Windows\\System32\\cmd.exe</Data><Data Name='CommandLine'>cmd.exe /c echo " + `${n}</Data>` +
  "<Data Name='User'>EXAMPLE\\alice</Data></EventData></Event>\n";

test('the fields of a profile are in the event, a named one as Name=value', engineTest, async () => {
  const e = await withSource({ fields: 'sysmon' });
  e.text(run(1, 50).map(sysmon).join(''));
  const p = await e.start();
  await p.reach(50);
  await p.stop();
  e.close();
  const events = e.events();
  assert.equal(events.length, 50, e.err());
  events.forEach((event, i) => {
    assert.match(event, /^~\S+ \d+ /);
    assert.match(event, / EventCode=1 /);
    assert.match(event, / \S*\|host1\.example\.com /);
    assert.ok(event.includes('|C:\\Windows\\System32\\cmd.exe '), event);
    assert.ok(event.includes(`|${1000001 + i}`), event);
  });
});

test('two stanzas with settings of their own go on through a restart and the end of one engine, each event once', engineTest, async () => {
  const f = await forwarder();
  const [log, traceLog] = ['app.log', 'trace.log'].map((name) => join(f.ckpt, name));
  const line = (n) => `2026-12-24 10:00:00 INFO order service accepted request seq=${1000000 + n} from client\n`;
  const write = (from, to) => { for (const n of run(from, to)) { appendFileSync(log, line(n)); appendFileSync(traceLog, trace(n)); } };
  const start = () => f.start(0, ENGINE, null, { path: log, start: 'head' },
    { b: { path: traceLog, start: 'head', host: 'web2', event_start: '^\\d{4}-' } });
  let before = '';
  const events = (p, stanza) => (before + p.out()).split('</event>\n').filter((e) => e.includes(`stanza="tenx_pipe://${stanza}"`));
  const reach = async (p, count) => {
    for (let i = 0; i < 600 && ['a', 'b'].some((s) => events(p, s).length < count); i++) await wait(100);
    await wait(2000);
  };
  write(1, 100);
  const p = await start();
  await reach(p, 100);
  write(101, 200);
  await p.stop();
  before = p.out();
  write(201, 300);
  const q = await start();
  await reach(q, 300);
  const pid = (s) => Number(readdirSync('/proc').find((p) => {
    try {
      return /^\d+$/.test(p) && readFileSync(`/proc/${p}/cmdline`, 'utf8').includes(`splunkUFSettings\0${join(f.ckpt, s)}/`);
    } catch {
      return false;
    }
  }));
  const [a, b] = [pid('a'), pid('b')];
  process.kill(a, 'SIGKILL');
  write(301, 400);
  for (let i = 0; i < 80 && events(q, 'b').length < 400; i++) await wait(100);
  assert.equal(events(q, 'b').length, 400, 'the other engine goes on');
  assert.equal(events(q, 'a').length, 300);
  await reach(q, 400);
  assert.notEqual(pid('a'), a);
  assert.equal(pid('b'), b);
  await q.stop();
  f.close();
  const numbers = (s, base) => events(q, s).map((e) => [...e.matchAll(/\b([12]0\d{5})\b/g)].map((m) => Number(m[1]) - base)[0]).sort((x, y) => x - y);
  assert.deepEqual(numbers('a', 1000000), run(1, 400), q.err());
  assert.deepEqual(numbers('b', 1000000), run(1, 400), q.err());
  for (const e of events(q, 'a')) assert.match(e, /<host>app1<\/host><source>[^<]*app\.log<\/source>/);
  for (const e of events(q, 'b')) assert.match(e, /<host>web2<\/host><source>[^<]*trace\.log<\/source>[^]*\b20\d{5}\b/);
});

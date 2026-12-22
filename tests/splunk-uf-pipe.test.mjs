// The Universal Forwarder add-on TA-tenx-pipe: the Fluent Bit configuration its awk script
// writes from the input configuration splunkd sends, and the <event> elements its Lua filter
// writes, the gate and the sender awk scripts, and the spool the input script copies from. The
// Lua tests run when luajit or lua is on the PATH, and the tests of the input script on Linux.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { createServer, connect } from 'node:net';
import { appendFileSync, chmodSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, renameSync, statSync, writeFileSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
const bin = join(here, '..', 'pipelines', 'run', 'modules', 'input', 'forwarder', 'splunkUF',
  'addon', 'TA-tenx-pipe', 'bin');

const esc = (s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

function input(ckpt, stanzas) {
  const body = Object.entries(stanzas).map(([name, params]) =>
    `<stanza name="tenx_pipe://${name}">` +
    Object.entries(params).map(([k, v]) => `<param name="${k}">${esc(v)}</param>`).join('') +
    '</stanza>').join('');
  return `<input><server_host>app1</server_host><checkpoint_dir>${ckpt}</checkpoint_dir>` +
    `<configuration>${body}</configuration></input>`;
}

const TEMPLATES = { index: 'tenx_dml', port: '24225', disabled: '0' };

function generate(stanzas, ckpt = mkdtempSync(join(tmpdir(), 'tenx-pipe-'))) {
  const conf = join(ckpt, 'conf');
  const r = spawnSync('awk', ['-v', `bin=${bin}`, '-v', `conf=${conf}`, '-f', join(bin, 'tenx_pipe.awk')],
    { input: input(ckpt, stanzas), encoding: 'utf8' });
  const fb = existsSync(conf + '.fb') ? readFileSync(conf + '.fb', 'utf8') : '';
  return { code: r.status, stderr: r.stderr, fb, ckpt };
}

// The [INPUT] tail section of one stanza.
function tail(fb, stanza) {
  const sections = fb.split(/\n(?=\[)/);
  return sections.find((s) => s.startsWith('[INPUT]') && s.includes(`Tag              tenx_pipe.${stanza}\n`)) ?? '';
}

test('a new file is read from its end unless start = head', () => {
  const r = generate({ templates: TEMPLATES, a: { path: '/var/log/a.log' }, b: { path: '/var/log/b.log', start: 'head' } });
  assert.equal(r.code, 0, r.stderr);
  assert.match(tail(r.fb, 'a'), /Read_from_Head\s+false/);
  assert.match(tail(r.fb, 'b'), /Read_from_Head\s+true/);
});

test('a stanza with saved positions reads from them', () => {
  const ckpt = mkdtempSync(join(tmpdir(), 'tenx-pipe-'));
  writeFileSync(join(ckpt, 'a.db'), '');
  const r = generate({ templates: TEMPLATES, a: { path: '/var/log/a.log' } }, ckpt);
  assert.equal(r.code, 0, r.stderr);
  assert.match(tail(r.fb, 'a'), /Read_from_Head\s+true/);
});

test('a line longer than the buffer is skipped', () => {
  const r = generate({ templates: TEMPLATES, a: { path: '/var/log/a.log' } });
  assert.match(tail(r.fb, 'a'), /Skip_Long_Lines\s+On/);
});

test('each buffer on disk has a limit', () => {
  const r = generate({ templates: { ...TEMPLATES, buffer_limit: '20M' }, a: { path: '/var/log/a.log' } });
  const outputs = r.fb.split(/\n(?=\[)/).filter((s) => s.startsWith('[OUTPUT]'));
  assert.equal(outputs.length, 2);
  for (const o of outputs) assert.match(o, /storage\.total_limit_size 20M/);
});

test('only the add-on sets the _tenx keys of a returned record', () => {
  const r = generate({ templates: TEMPLATES, a: { path: '/var/log/a.log', index: 'main' } });
  assert.doesNotMatch(r.fb, /\bAdd\s+_tenx_/);
  const filters = r.fb.split(/\n(?=\[)/).filter((s) => s.startsWith('[FILTER]') && s.includes('Name             modify'));
  const strip = filters.findIndex((s) => /Match\s+tenx\.\*\n/.test(s));
  const set = filters.findIndex((s) => s.includes('Set              _tenx_stanza tenx_pipe://a'));
  assert.ok(strip >= 0 && set > strip, 'keys are removed before they are set');
  for (const key of ['_tenx_stanza', '_tenx_host', '_tenx_index']) assert.match(filters[strip], new RegExp(`Remove\\s+${key}\\n`));
});

test('an invalid stanza is skipped and the others run', () => {
  const r = generate({
    templates: TEMPLATES,
    good: { path: '/var/log/good.log' },
    newline: { path: '/var/log/x.log\n[OUTPUT]\n    Name stdout' },
    comma: { path: '/var/log/x.log,/etc/shadow' },
    start: { path: '/var/log/s.log', start: 'middle' },
    receiver: { path: '/var/log/r.log', receiver: 'host:1' },
  });
  assert.equal(r.code, 0, r.stderr);
  assert.ok(tail(r.fb, 'good'));
  for (const s of ['newline', 'comma', 'start', 'receiver']) {
    assert.equal(tail(r.fb, s), '');
    assert.match(r.stderr, new RegExp(`\\[tenx_pipe://${s}\\] skipped: `));
  }
  assert.doesNotMatch(r.fb, /Name stdout|\/etc\/shadow/);
});

test('a disabled stanza is left out', () => {
  const r = generate({ templates: TEMPLATES, a: { path: '/var/log/a.log' }, off: { path: '/var/log/off.log', disabled: '1' } });
  assert.equal(r.code, 0, r.stderr);
  assert.ok(tail(r.fb, 'a'));
  assert.equal(tail(r.fb, 'off'), '');
});

test('the input exits when no source stanza is valid', () => {
  const r = generate({ templates: TEMPLATES, bad: { path: '/var/log/a.log,b' } });
  assert.equal(r.code, 1);
});

const lua = ['luajit', 'lua'].find((cmd) => spawnSync(cmd, ['-v']).status === 0);

// Runs a Lua chunk after loading the filter; the chunk writes its results to stdout.
function runLua(chunk) {
  const r = spawnSync(lua, ['-e', `dofile(${JSON.stringify(join(bin, 'tenx_pipe.lua'))})\n${chunk}`], { encoding: 'latin1' });
  assert.equal(r.status, 0, r.stderr);
  return r;
}

const EVENT = (log) => `local code, ts, rec = to_xml("tenx.tenx_pipe.a", {sec = 1, nsec = 0},
  {log = ${log}, source = "/var/log/a.log", _tenx_stanza = "tenx_pipe://a", _tenx_host = "app1"})
io.write(code, " ", rec._tenx_xml)`;

test('control characters become character references', { skip: !lua }, () => {
  const r = runLua(EVENT('"a\\27[31mb\\1c\\tc<&>"'));
  assert.match(r.stdout, /<data>a&#27;\[31mb&#1;c\tc&lt;&amp;&gt;<\/data>/);
});

test('NUL, bytes outside UTF-8 and U+FFFE become \\xHH text', { skip: !lua }, () => {
  const r = runLua(EVENT('"x\\255y\\237\\160\\128z\\239\\191\\190w\\0v\\195"'));
  assert.ok(r.stdout.includes('<data>x\\xFFy\\xED\\xA0\\x80z\\xEF\\xBF\\xBEw\\x00v\\xC3</data>'), r.stdout);
});

test('the input side repairs UTF-8 and drops the newline Fluent Bit keeps after a joined event', { skip: !lua }, () => {
  const r = runLua(`local code, ts, rec = prepare("tenx_pipe.a", 1, {log = "first\\nsecond\\255\\n"})
io.write(code, " ", rec.log)`);
  assert.equal(r.stdout, '2 first\nsecond\\xFF');
});

test('a record with no stanza is dropped with a message', { skip: !lua }, () => {
  const r = runLua(`local code = to_xml("tenx.other", {sec = 1, nsec = 0}, {log = "x"}) io.write(code)`);
  assert.equal(r.stdout, '-1');
  assert.match(r.stderr, /tenx_pipe: dropped a record with tag tenx\.other/);
});

test("the Receiver's connection notice is dropped without a message", { skip: !lua }, () => {
  const r = runLua(`local code = to_xml("tenx.tenx-stdout", {sec = 1, nsec = 0},
  {message = "10x engine connected to 127.0.0.1:24225"}) io.write(code)`);
  assert.equal(r.stdout, '-1');
  assert.equal(r.stderr, '');
});

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms, false));

// Starts the input with a stand-in for Fluent Bit, writes `line` to a splunkd log and returns
// whether the stand-in and the input still run three seconds later, and after a SIGTERM.
async function endsOn(logFile, line, rotate = false) {
  const home = mkdtempSync(join(tmpdir(), 'tenx-home-'));
  const logs = join(home, 'var', 'log', 'splunk');
  const ckpt = join(home, 'ckpt');
  mkdirSync(logs, { recursive: true });
  mkdirSync(ckpt);
  for (const f of ['splunkd.log', 'splunkd_stderr.log']) writeFileSync(join(logs, f), '');
  const fluentbit = join(home, 'fluent-bit');
  writeFileSync(fluentbit, '#!/bin/sh\nexec sleep 60\n');
  chmodSync(fluentbit, 0o755);
  const child = spawn('/bin/sh', [join(bin, 'tenx_pipe.sh')],
    { env: { ...process.env, SPLUNK_HOME: home }, stdio: ['pipe', 'ignore', 'inherit'] });
  const exited = new Promise((resolve) => child.on('exit', () => resolve(true)));
  child.stdin.end(input(ckpt, { templates: { ...TEMPLATES, fluentbit }, a: { path: '/var/log/a.log' } }));
  const pidfile = join(ckpt, 'fluent-bit.pid');
  for (let i = 0; i < 50 && !existsSync(pidfile); i++) await wait(100);
  await wait(1000);
  const fb = Number(readFileSync(pidfile, 'utf8'));
  if (rotate) {
    renameSync(join(logs, logFile), join(logs, logFile + '.1'));
    writeFileSync(join(logs, logFile), 'first line of the new file\n');
    await wait(1500);
  }
  appendFileSync(join(logs, logFile), line + '\n');
  await wait(3000);
  const runs = (pid) => existsSync(`/proc/${pid}`);
  const after = { fluentBit: runs(fb), input: runs(child.pid) };
  child.kill('SIGTERM');
  await exited;
  await wait(500);
  return { ...after, fluentBitLeft: runs(fb) };
}

const linux = process.platform === 'linux';

test('Fluent Bit stops when splunkd logs its shutdown', { skip: !linux }, async () => {
  assert.deepEqual(await endsOn('splunkd.log',
    '12-22-2026 02:16:15.831 +0000 INFO  Shutdown [6012 Shutdown] - Shutting down splunkd'),
  { fluentBit: false, input: true, fluentBitLeft: false });
  assert.deepEqual(await endsOn('splunkd_stderr.log',
    '2026-12-22 02:16:15.767 +0000 Interrupt signal received sent by PID 6109, command="splunk restart"'),
  { fluentBit: false, input: true, fluentBitLeft: false });
});

test('the shutdown line is seen after splunkd.log is rotated', { skip: !linux }, async () => {
  assert.deepEqual(await endsOn('splunkd.log',
    '12-22-2026 02:16:15.831 +0000 INFO  Shutdown [6012 Shutdown] - Shutting down splunkd', true),
  { fluentBit: false, input: true, fluentBitLeft: false });
});

test('Fluent Bit goes on through lines that quote the shutdown line', { skip: !linux }, async () => {
  const shutdown = '12-22-2026 02:16:15.831 +0000 INFO  Shutdown [6012 Shutdown] - Shutting down splunkd';
  assert.deepEqual(await endsOn('splunkd.log', [
    '12-22-2026 02:16:15.831 +0000 INFO  TailReader [6012 tailreader0] - Shutting down splunkd',
    `12-22-2026 02:16:15.831 +0000 ERROR ExecProcessor [4603 ExecProcessor] - message from "a.sh" ${shutdown}`,
    '12-22-2026 02:16:15.831 +0000 ERROR ExecProcessor [4603 ExecProcessor] - message from "a.sh" Interrupt signal received',
  ].join('\n')), { fluentBit: true, input: true, fluentBitLeft: false });
});

// A gate that keeps its state between calls. Each connection is
// [local port, remote address as in /proc/net/tcp, state, timer, retransmits].
function gate(indexers) {
  const dir = mkdtempSync(join(tmpdir(), 'tenx-gate-'));
  const [known, state, next] = ['known', 'state', 'next'].map((f) => join(dir, f));
  writeFileSync(known, indexers.join('\n') + '\n');
  writeFileSync(state, '');
  return (...connections) => {
    const lines = connections.map(([port, remote, st = '01', timer = '00', retransmits = '00000000'], i) =>
      `   ${i}: 030013AC:${port} ${remote} ${st} 00000000:00000000 ${timer}:00000000 ${retransmits}  1000 0 1`);
    const r = spawnSync('awk', ['-v', `state=${next}`, '-f', join(bin, 'tenx_gate.awk'), known, state, '-'],
      { input: ['  sl  local_address rem_address   st', ...lines].join('\n') + '\n', encoding: 'utf8' });
    assert.equal(r.status, 0, r.stderr);
    renameSync(next, state);
    return r.stdout.trim();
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

test('the gate is open while one of several indexers works, or when none is known', () => {
  assert.equal(gate(['172.19.0.2:9997', '172.19.0.4:9997'])(['A001', A, ...RETRY], ['A002', B]), 'open');
  assert.equal(gate([])(), 'open');
});

function send(text) {
  const count = join(mkdtempSync(join(tmpdir(), 'tenx-send-')), 'count');
  const r = spawnSync('awk', ['-v', `count=${count}`, '-f', join(bin, 'tenx_send.awk')],
    { input: text, encoding: 'utf8', env: { ...process.env, LC_ALL: 'C' } });
  assert.equal(r.status, 0, r.stderr);
  return { out: r.stdout, count: existsSync(count) ? Number(readFileSync(count, 'utf8')) : 0 };
}

test('the sender passes whole events and counts their bytes', () => {
  const one = '<event stanza="a"><data>é</data></event>\n';
  const two = '<event stanza="a"><data>first\nsecond</data></event>\n';
  const cut = '<event stanza="a"><data>thi';
  assert.deepEqual(send(one + two + cut), { out: one + two, count: Buffer.byteLength(one + two) });
  assert.deepEqual(send(cut), { out: '', count: 0 });
});

test('the sender drops an event a killed Fluent Bit left unfinished', () => {
  const cut = '<event stanza="a"><data>thi';
  const whole = '<event stanza="a"><data>this</data></event>\n';
  assert.deepEqual(send(cut + whole), { out: whole, count: cut.length + whole.length });
});

// A forwarder's home with an indexer the input script sees as connected until drop() is called.
async function forwarder() {
  const home = mkdtempSync(join(tmpdir(), 'tenx-home-'));
  const logs = join(home, 'var', 'log', 'splunk');
  const ckpt = join(home, 'ckpt');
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
  // The stand-in for Fluent Bit writes numbered events and goes on from the last number.
  const start = async (ms, settings = {}, pad = 0) => {
    const fluentbit = join(home, 'fluent-bit');
    writeFileSync(fluentbit, `#!/bin/sh
d=$(dirname "$3"); n=$(cat "$d/n" 2>/dev/null || echo 0); pad=$(printf '%0${pad || 1}d' 0)
while :; do n=$((n + 1)); echo "$n" > "$d/n"
echo "<event stanza=\\"a\\"><data>$n $pad</data></event>" >> "$d/spool/events"; sleep 0.05; done
`);
    chmodSync(fluentbit, 0o755);
    const child = spawn('/bin/sh', [join(bin, 'tenx_pipe.sh')],
      { env: { ...process.env, SPLUNK_HOME: home }, stdio: ['pipe', 'pipe', 'pipe'] });
    let out = '', err = '';
    child.stdout.on('data', (d) => { out += d; });
    child.stderr.on('data', (d) => { err += d; });
    const closed = new Promise((resolve) => child.on('close', resolve));
    child.stdin.end(input(ckpt, { templates: { ...TEMPLATES, fluentbit, ...settings }, a: { path: '/var/log/a.log' } }));
    await wait(ms);
    return {
      numbers: () => [...out.matchAll(/<data>(\d+) /g)].map((m) => Number(m[1])),
      err: () => err,
      stop: async () => { child.kill('SIGTERM'); await closed; },
    };
  };
  return { spool: join(ckpt, 'spool'), start, drop, reconnect: dial, close: () => { drop(); server.close(); } };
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
  // The state names the splunkd that wrote it, and both runs here have the same parent.
  const closed = join(f.spool, 'closed');
  writeFileSync(closed, readFileSync(closed, 'utf8').replace(/^\S+/, 'earlier'));
  await f.reconnect();
  const q = await f.start(3000, { replay: '2' });
  await q.stop();
  f.close();
  const again = q.numbers();
  assert.ok(again[0] > 1 && again[0] < last, `starts at ${again[0]}, the first run ended at ${last}`);
  assert.ok(again.at(-1) > last);
  assert.deepEqual(again, run(again[0], again.at(-1)));
});

test('a full spool drops its oldest events with a message', { skip: !linux }, async () => {
  const f = await forwarder();
  f.drop();
  const p = await f.start(12000, { buffer_limit: '1M' }, 20000);
  const held = readdirSync(f.spool).filter((n) => n.startsWith('events'))
    .reduce((sum, n) => sum + statSync(join(f.spool, n)).size, 0);
  await p.stop();
  f.close();
  assert.ok(held < 1.3 * 1024 * 1024, `the spool holds ${held} bytes`);
  assert.match(p.err(), /tenx_pipe: dropped the oldest \d+ bytes of the spool to stay under buffer_limit/);
  assert.deepEqual(p.numbers(), []);
});

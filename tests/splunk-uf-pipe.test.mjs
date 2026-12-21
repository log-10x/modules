// The Universal Forwarder add-on TA-tenx-pipe: the Fluent Bit configuration its awk script
// writes from the input configuration splunkd sends, and the <event> elements its Lua filter
// writes. The Lua tests run when luajit or lua is on the PATH.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, writeFileSync, existsSync } from 'node:fs';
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

import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { test } from 'node:test';
import { parseSecret, sync } from '../hosts/rocket/truenas-certificate.mjs';

// Ephemeral test-only key pairs are generated in memory inside the Nix sandbox.
function fixture(days, sans = 'DNS:truenas.jetersen.dev,DNS:truenas.lan.jetersen.dev') {
  const pem = execFileSync('openssl', [
    'req', '-new', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1',
    '-noenc', '-subj', '/CN=fixture', '-addext', `subjectAltName=${sans}`, '-days', String(days),
    '-keyout', '-', '-out', '-',
  ], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
  const [key, cert] = pem.split(/(?=-----BEGIN CERTIFICATE-----)/);
  return { data: { 'tls.crt': Buffer.from(cert).toString('base64'), 'tls.key': Buffer.from(key).toString('base64') } };
}

const old = parseSecret(fixture(1));
const secret = fixture(30);
const next = parseSecret(secret);
const skip = async () => {};

test('rejects missing SAN, mismatched key and expired leaf', () => {
  assert.throws(() => parseSecret(fixture(2, 'DNS:truenas.jetersen.dev')), /Invalid TLS/);
  assert.throws(() => parseSecret({ data: { ...secret.data, 'tls.key': fixture(1).data['tls.key'] } }), /Invalid TLS/);
  assert.throws(() => parseSecret(secret, Date.now() + 40 * 86400000), /Invalid TLS/);
  assert.match(next.payload.name, /^truenas_[0-9a-f]{12}$/);
});

test('same leaf is a no-op and stale secrets cannot downgrade the UI', async () => {
  const read = async () => next.leaf;
  const fail = async () => assert.fail('unexpected API call');
  await sync(next, read, fail);
  await assert.rejects(sync(old, read, fail), /older certificate/);
});

function nas({ imported = false, failJob = false, wrongId = false, wrongLeaf = false } = {}) {
  const calls = [];
  let sessions = 0;
  let polls = 0;
  let restarts = 0;
  const read = async () => {
    if (!calls.includes('system.general.update') || wrongLeaf) return old.leaf;
    if (++restarts === 1) throw new Error('UI restarting');
    return next.leaf;
  };
  const login = async run => {
    sessions += 1;
    return run(async (method, param, options) => {
      calls.push(method);
      switch (method) {
        case 'certificate.query':
          if (param[0][0] === 'id') return { certificate: old.payload.certificate };
          return imported ? [{ id: 2, certificate: next.payload.certificate }] : [];
        case 'certificate.create':
          assert.ok(param === next.payload);
          return 23;
        case 'core.get_jobs':
          assert.deepEqual(param, [['id', '=', 23]]);
          assert.deepEqual(options, { get: true, select: ['state'] });
          if (failJob) return { state: 'FAILED' };
          if (++polls === 1) return { state: 'RUNNING' };
          imported = true;
          return { state: 'SUCCESS' };
        case 'system.general.config':
          return { ui_certificate: { id: sessions === 1 || wrongId ? 1 : 2 } };
        case 'system.general.update':
          assert.deepEqual(param, { ui_certificate: 2, ui_restart_delay: 3, rollback_timeout: 120 });
          return {};
        case 'system.general.checkin':
          assert.equal(sessions, 2);
          assert.equal(restarts, 2);
          return null;
        default: assert.fail('unexpected RPC');
      }
    });
  };
  return { calls, run: () => sync(next, read, login, skip) };
}

test('imports once and verifies the restarted UI in a fresh session', async () => {
  for (const imported of [false, true]) {
    const { calls, run } = nas({ imported });
    await run();
    assert.equal(calls.includes('certificate.create'), !imported);
    assert.equal(calls.at(-1), 'system.general.checkin');
  }
});

test('failed import, stale served leaf and wrong configured ID never check in', async t => {
  let now = Date.now();
  t.mock.method(Date, 'now', () => (now += 5000));
  for (const fault of ['failJob', 'wrongLeaf', 'wrongId']) {
    const { calls, run } = nas({ [fault]: true });
    await assert.rejects(run(), /import failed|rollback|concurrently/);
    assert.equal(calls.includes('system.general.checkin'), false);
    assert.equal(calls.includes('system.general.update'), fault !== 'failJob');
  }
});

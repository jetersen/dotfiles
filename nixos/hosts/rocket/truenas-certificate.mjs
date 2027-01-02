// Rocket reads the existing TLS Secret. No TrueNAS credentials enter the cluster.
import { execFileSync } from 'node:child_process';
import { createPrivateKey, X509Certificate } from 'node:crypto';
import { on, once } from 'node:events';
import { setTimeout as sleep } from 'node:timers/promises';
import { connect } from 'node:tls';

const host = 'truenas.jetersen.dev';
const alias = 'truenas.lan.jetersen.dev';

// Only these static errors may reach the journal. RPC and kubectl errors can include credentials.
class SyncError extends Error {}

export function parseSecret({ data }, now = Date.now()) {
  const certificate = Buffer.from(data['tls.crt'], 'base64').toString();
  const privatekey = Buffer.from(data['tls.key'], 'base64').toString();
  const leaf = new X509Certificate(certificate);
  if (!leaf.checkPrivateKey(createPrivateKey(privatekey)) ||
      ![host, alias].every(name => leaf.checkHost(name, { subject: 'never', wildcards: false })) ||
      !(leaf.validFromDate <= now && now < leaf.validToDate)) {
    throw new SyncError('Invalid TLS key pair, SANs or validity period');
  }
  const name = 'truenas_' + leaf.fingerprint256.replaceAll(':', '').slice(0, 12).toLowerCase();
  return { leaf, payload: { name, create_type: 'CERTIFICATE_CREATE_IMPORTED', certificate, privatekey } };
}

async function servedLeaf() {
  const socket = connect({ host, servername: host, port: 443, rejectUnauthorized: true });
  try {
    await once(socket, 'secureConnect', { signal: AbortSignal.timeout(5000) });
    return socket.getPeerX509Certificate();
  } finally {
    socket.destroy();
  }
}

async function session(run) {
  const socket = new WebSocket(`wss://${host}/api/current`);
  const closed = new AbortController();
  socket.addEventListener('close', () => closed.abort());
  socket.addEventListener('error', () => closed.abort());
  const timeout = () => AbortSignal.any([closed.signal, AbortSignal.timeout(8000)]);
  let sequence = 0;
  async function rpc(method, ...params) {
    const id = ++sequence;
    socket.send(JSON.stringify({ jsonrpc: '2.0', id, method, params }));
    for await (const [event] of on(socket, 'message', { signal: timeout() })) {
      const reply = JSON.parse(event.data);
      if (reply.id !== id) continue;
      if (reply.error || reply.jsonrpc !== '2.0') throw new SyncError(`${method} failed`);
      return reply.result;
    }
  }

  try {
    await once(socket, 'open', { signal: timeout() });
    if (await rpc('auth.login_with_api_key', process.env.TRUENAS_TOKEN) !== true) {
      throw new SyncError('TrueNAS authentication failed');
    }
    return await run(rpc);
  } finally {
    socket.close();
  }
}

async function importCertificate(rpc, { leaf, payload }, wait) {
  const lookup = () => rpc('certificate.query', [['name', '=', payload.name]], {
    select: ['id', 'certificate'],
  });
  let [entry] = await lookup();
  if (!entry) {
    const id = await rpc('certificate.create', payload);
    if (!Number.isInteger(id)) throw new SyncError('Missing certificate import job');
    const deadline = Date.now() + 45000;
    while (true) {
      const { state } = await rpc('core.get_jobs', [['id', '=', id]], { get: true, select: ['state'] });
      if (state === 'SUCCESS') break;
      if (!['WAITING', 'RUNNING'].includes(state) || Date.now() >= deadline) {
        throw new SyncError('Certificate import failed or timed out');
      }
      await wait(1000);
    }
    [entry] = await lookup();
  }
  if (!Number.isInteger(entry?.id) || new X509Certificate(entry.certificate).fingerprint256 !== leaf.fingerprint256) {
    throw new SyncError('Imported certificate does not match the Secret');
  }
  return entry.id;
}

export async function sync(desired, read = servedLeaf, login = session, wait = sleep) {
  const current = await read();
  const { leaf } = desired;
  if (current.fingerprint256 === leaf.fingerprint256) return 'Certificate already current';
  if (leaf.validToDate <= current.validToDate) throw new SyncError('Refusing to install an older certificate');

  const id = await login(async rpc => {
    const target = await importCertificate(rpc, desired, wait);
    const config = await rpc('system.general.config');
    const active = config.ui_certificate?.id;
    if (!Number.isInteger(active) || active === target) throw new SyncError('Unexpected UI configuration');
    const { certificate } = await rpc('certificate.query', [['id', '=', active]], {
      get: true, select: ['certificate'],
    });
    if (new X509Certificate(certificate).fingerprint256 !== current.fingerprint256) {
      throw new SyncError('Configured UI certificate differs from the active certificate');
    }
    await rpc('system.general.update', {
      ui_certificate: target, ui_restart_delay: 3, rollback_timeout: 120,
    });
    return target;
  });

  // A UI restart closes the old WebSocket. Confirm only a fresh, trusted connection
  // presenting the requested leaf. On failure TrueNAS rolls back without a check-in.
  const deadline = Date.now() + 60000;
  while (Date.now() < deadline) {
    await wait(3000);
    const served = await read().catch(() => null);
    if (served?.fingerprint256 !== leaf.fingerprint256) continue;
    await login(async rpc => {
      const config = await rpc('system.general.config');
      if (config.ui_certificate?.id !== id) throw new SyncError('UI certificate changed concurrently');
      await rpc('system.general.checkin');
    });
    return 'Verified and confirmed the renewed TrueNAS UI certificate';
  }
  throw new SyncError('The renewed certificate did not become active; awaiting automatic rollback');
}

if (import.meta.main) {
  try {
    const base = new URL(process.env.TRUENAS_HOST);
    if (![`https://${host}/`, `https://${alias}/`].includes(base.href) ||
        !process.env.TRUENAS_TOKEN || process.env.NODE_TLS_REJECT_UNAUTHORIZED === '0') {
      throw new SyncError('Invalid TrueNAS endpoint, credentials or TLS settings');
    }
    const raw = execFileSync('kubectl', [
      '--context', 'homelab', '-n', 'cert-manager', 'get', 'secret', 'truenas-tls', '-o', 'json',
    ], {
      env: { HOME: process.env.HOME, PATH: process.env.PATH },
      stdio: ['ignore', 'pipe', 'ignore'], timeout: 20000,
    });
    console.log(await sync(parseSecret(JSON.parse(raw))));
  } catch (error) {
    console.error(error instanceof SyncError ? error.message : 'TrueNAS TLS sync failed. Check Varlock, kubectl and trusted HTTPS.');
    process.exitCode = 1;
  }
}

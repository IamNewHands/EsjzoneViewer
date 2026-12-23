import { connect } from 'cloudflare:sockets';

const DEFAULT_ALLOWED = 'www.esjzone.cc,www.esjzone.one,esjzone.cc,esjzone.one';

// Reverse-proxy prefixes -> upstream origin host. Requests must carry the tunnel token.
const PROXY_PREFIXES = [
  ['/esj/', 'www.esjzone.cc'],
  ['/esj1/', 'www.esjzone.one'],
];

function parseDst(value) {
  if (!value) return null;
  const idx = value.lastIndexOf(':');
  if (idx <= 0) return null;
  const host = value.slice(0, idx).trim().toLowerCase();
  const port = Number(value.slice(idx + 1));
  if (!host || port !== 443) return null;
  return { host, port };
}

function json(status, body) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8' },
  });
}

function authorized(request, env) {
  const expected = env.TUNNEL_TOKEN;
  const auth = request.headers.get('Authorization') || '';
  return Boolean(expected) && auth === `Bearer ${expected}`;
}

function originOverrides(env) {
  if (!env.ORIGIN_OVERRIDES) return {};
  try {
    return JSON.parse(env.ORIGIN_OVERRIDES);
  } catch {
    return {};
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === '/health') return json(200, { ok: true });

    for (const [prefix, upstreamHost] of PROXY_PREFIXES) {
      if (url.pathname === prefix.slice(0, -1) || url.pathname.startsWith(prefix)) {
        if (!authorized(request, env)) return json(401, { error: 'unauthorized' });
        const suffix = url.pathname.slice(prefix.length - 1) || '/';
        return proxyRequest(request, url, upstreamHost, suffix);
      }
    }

    if (url.pathname !== '/tunnel') return json(404, { error: 'not_found' });
    if ((request.headers.get('Upgrade') || '').toLowerCase() !== 'websocket') {
      return json(426, { error: 'upgrade_required' });
    }
    if (!authorized(request, env)) return json(401, { error: 'unauthorized' });

    const dst = parseDst(request.headers.get('X-Tunnel-Dst'));
    const allowed = new Set(
      (env.ALLOWED_HOSTS || DEFAULT_ALLOWED).split(',').map((s) => s.trim().toLowerCase()).filter(Boolean),
    );
    if (!dst || !allowed.has(dst.host)) return json(403, { error: 'host_not_allowed' });

    const overrides = originOverrides(env);
    const connectHost = (overrides[dst.host] || dst.host).toLowerCase();

    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    server.accept();
    relay(server, connectHost, dst.port);
    return new Response(null, { status: 101, webSocket: client });
  },
};

async function proxyRequest(request, url, upstreamHost, suffix) {
  const target = new URL(`https://${upstreamHost}${suffix}${url.search}`);
  const headers = new Headers(request.headers);
  for (const name of [
    'host', 'authorization', 'connection', 'keep-alive', 'proxy-connection',
    'transfer-encoding', 'upgrade', 'content-length', 'cf-connecting-ip',
    'cf-ipcountry', 'cf-ray', 'cf-visitor', 'cf-worker', 'cdn-loop',
    'x-forwarded-for', 'x-forwarded-proto', 'x-forwarded-host', 'x-real-ip',
  ]) {
    headers.delete(name);
  }
  // Make same-origin checks pass upstream.
  headers.set('origin', `https://${upstreamHost}`);
  const referer = headers.get('referer');
  if (referer) {
    try {
      const ref = new URL(referer);
      headers.set('referer', `https://${upstreamHost}${ref.pathname}${ref.search}`);
    } catch {
      headers.delete('referer');
    }
  }

  const init = { method: request.method, headers, redirect: 'manual' };
  if (request.method !== 'GET' && request.method !== 'HEAD') init.body = request.body;

  const started = Date.now();
  const upstream = await fetch(target, init);
  const out = new Headers(upstream.headers);
  out.delete('content-length');
  out.delete('content-encoding');
  out.delete('transfer-encoding');
  out.delete('connection');
  out.set('x-esj-proxy', 'worker');
  out.set('x-esj-proxy-ms', String(Date.now() - started));
  return new Response(upstream.body, { status: upstream.status, headers: out });
}

async function relay(ws, host, port) {
  let socket;
  try {
    socket = connect({ hostname: host, port });
  } catch (e) {
    console.log('connect_error', String(e));
    try { ws.close(1011, 'connect_failed'); } catch {}
    return;
  }

  const writer = socket.writable.getWriter();
  const reader = socket.readable.getReader();
  const encoder = new TextEncoder();
  let chain = Promise.resolve();
  let closed = false;

  const cleanup = (code, reason) => {
    if (closed) return;
    closed = true;
    try { reader.cancel(); } catch {}
    try { writer.abort(); } catch {}
    try { socket.close(); } catch {}
    try { ws.close(code, reason); } catch {}
  };

  ws.addEventListener('message', (event) => {
    const data = event.data;
    const chunk = typeof data === 'string' ? encoder.encode(data) : new Uint8Array(data);
    if (!chunk.byteLength) return;
    // Cloudflare sockets: concurrent writer.write() calls can reorder bytes.
    chain = chain.then(() => writer.write(chunk)).catch((e) => {
      console.log('write_error', String(e));
      cleanup(1011, 'write_failed');
    });
  });
  ws.addEventListener('close', () => cleanup(1000, 'ws_closed'));
  ws.addEventListener('error', () => cleanup(1011, 'ws_error'));

  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      if (value && value.byteLength) ws.send(value);
    }
  } catch (e) {
    console.log('read_error', String(e));
    cleanup(1011, 'read_failed');
    return;
  }
  cleanup(1000, 'remote_eof');
}

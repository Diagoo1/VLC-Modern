#!/usr/bin/env node
// Dependency-free companion host for Linux/macOS/Windows. Nothing is fetched
// from arbitrary URLs: the optional desktop proxy has one explicit LAN origin.
import http from 'node:http';
import https from 'node:https';
import { isIP } from 'node:net';
import { readFile, stat } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), 'web');
const MIME = { html: 'text/html; charset=utf-8', css: 'text/css; charset=utf-8', mjs: 'application/javascript; charset=utf-8', js: 'application/javascript; charset=utf-8', svg: 'image/svg+xml', webmanifest: 'application/manifest+json', json: 'application/json', txt: 'text/plain; charset=utf-8' };
export const ASSETS = new Set(['index.html', 'style.css', 'app.mjs', 'catalog-core.mjs', 'catalog-worker.mjs', 'manifest.webmanifest', 'icon.svg', 'sw.js', 'vendor/hls.min.js', 'vendor/HLS-LICENSE.txt', 'vendor/provenance.json']);
const COMMANDS = new Set(['playpause', 'stop', 'next', 'prev', 'back10', 'fwd10', 'volup', 'voldown', 'mute', 'fullscreen']);
export function privateIPv4(value) {
  if (isIP(value) !== 4) return false;
  const [a, b] = value.split('.').map(Number);
  return a === 127 || a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168);
}
export function desktopOrigin(value) {
  const url = new URL(value);
  if (url.protocol !== 'https:' || !privateIPv4(url.hostname) || url.username || url.password || url.pathname !== '/' || url.search || url.hash) throw Error('Desktop must be one HTTPS private IPv4 origin, without credentials or a path.');
  return url;
}
function headers(type) {
  return { 'Content-Type': type, 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff', 'X-Frame-Options': 'DENY', 'Referrer-Policy': 'no-referrer', 'Cross-Origin-Resource-Policy': 'same-origin',
    'Content-Security-Policy': "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self' https: http:; media-src 'self' https: http: blob:; img-src 'self' data:; worker-src 'self' blob:; manifest-src 'self'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'" };
}
export async function startCompanion(options = {}) {
  const bind = options.bind || '127.0.0.1', port = options.port ?? 8088;
  if (!privateIPv4(bind) || !Number.isInteger(port) || port < 0 || port > 65535) throw Error('Choose one loopback/private IPv4 address and valid port.');
  if (Boolean(options.cert) !== Boolean(options.key)) throw Error('Both --cert and --key are required for HTTPS.');
  if (bind !== '127.0.0.1' && !options.cert) throw Error('A LAN listener requires --cert and --key.');
  const upstream = options.desktop ? desktopOrigin(options.desktop) : null;
  const upstreamCA = options.desktopCA ? await readFile(options.desktopCA) : undefined;
  let active = 0;
  const proxyAgent = new https.Agent({ keepAlive: false, maxSockets: 8, ca: upstreamCA, rejectUnauthorized: true });
  const respond = (response, status, body, type = 'application/json; charset=utf-8') => { const bytes = Buffer.from(body); response.writeHead(status, { ...headers(type), 'Content-Length': bytes.length }); response.end(bytes); };
  let actualPort = port;
  const handler = async (request, response) => {
    active++;
    response.once('close', () => active--);
    try {
      if (active > 24) return respond(response, 429, '{"error":"busy"}');
      const sensitive = new Set(['host', 'origin', 'x-vlc-remote', 'content-length', 'transfer-encoding', 'sec-fetch-site']);
      const received = new Set();
      for (let i = 0; i < request.rawHeaders.length; i += 2) {
        const name = request.rawHeaders[i].toLowerCase();
        if (sensitive.has(name) && received.has(name)) return respond(response, 400, '{"error":"duplicate_header"}');
        received.add(name);
      }
      const host = request.headers.host;
      const scheme = options.cert ? 'https:' : 'http:';
      const expected = `${bind}:${actualPort}`;
      if (host !== expected && !(bind === '127.0.0.1' && host === `localhost:${actualPort}`)) return respond(response, 403, '{"error":"host"}');
      const origin = request.headers.origin;
      if (origin && origin !== `${scheme}//${host}`) return respond(response, 403, '{"error":"origin"}');
      if (request.headers['transfer-encoding'] || (request.headers['content-length'] && request.headers['content-length'] !== '0')) return respond(response, 413, '{"error":"body"}');
      if (request.url.length > 1024) return respond(response, 414, '{"error":"path"}');
      const url = new URL(request.url, `${scheme}//${host}`);
      if (url.origin !== `${scheme}//${host}`) return respond(response, 403, '{"error":"origin"}');
      if (request.method === 'GET' && (request.url === '/' || request.url === '/client')) { response.writeHead(302, { ...headers('text/plain'), Location: '/client/' }); return response.end(); }
      if (request.method === 'GET' && !url.search && url.pathname.startsWith('/client/')) {
        const name = url.pathname.slice(8) || 'index.html';
        if (!ASSETS.has(name) || request.url.includes('%') || request.url.includes('..')) return respond(response, 404, '{"error":"asset"}');
        const path = join(ROOT, name);
        if ((await stat(path)).size > 1024 * 1024) return respond(response, 413, '{"error":"asset_limit"}');
        return respond(response, 200, await readFile(path), MIME[name.split('.').pop()] || 'text/plain');
      }
      const status = request.method === 'GET' && request.url === '/api/status';
      const command = request.method === 'POST' && /^\/api\/cmd\?c=[a-z0-9]+$/.test(request.url) && COMMANDS.has(url.searchParams.get('c'));
      if (!status && !command) return respond(response, 404, '{"error":"route"}');
      if (!upstream) return respond(response, 503, '{"error":"desktop_not_configured"}');
      const token = request.headers['x-vlc-remote'];
      if (typeof token !== 'string' || !/^[a-f0-9]{64}$/.test(token)) return respond(response, 403, '{"error":"token"}');
      const fetchSite = request.headers['sec-fetch-site'];
      if (fetchSite && fetchSite !== 'same-origin' && fetchSite !== 'none') return respond(response, 403, '{"error":"site"}');
      // Token exists only for this request. No log, file, URL or persistent cache.
      await new Promise(resolve => {
        let settled = false;
        const done = (code, bytes) => { if (settled) return; settled = true; if (!response.destroyed) respond(response, code, bytes); resolve(); };
        const outbound = https.request(new URL(request.url, upstream), { method: request.method, agent: proxyAgent, timeout: 4000, headers: { 'X-VLC-Remote': token, Host: upstream.host } }, incoming => {
          const chunks = []; let length = 0;
          incoming.on('data', chunk => { length += chunk.length; if (length > 16384) outbound.destroy(Error('response_limit')); else chunks.push(chunk); });
          incoming.on('error', () => done(502, '{"error":"desktop_response"}'));
          incoming.on('end', () => done(incoming.statusCode || 502, Buffer.concat(chunks)));
        });
        outbound.on('timeout', () => outbound.destroy(Error('timeout')));
        outbound.on('error', () => done(502, '{"error":"desktop_connection"}'));
        response.once('close', () => outbound.destroy());
        outbound.end();
      });
    } catch { if (!response.headersSent && !response.destroyed) respond(response, 500, '{"error":"request_failed"}'); else response.destroy(); }
  };
  const config = { maxHeaderSize: 8192, requestTimeout: 5000, headersTimeout: 5000, keepAliveTimeout: 1000 };
  const server = options.cert ? https.createServer({ ...config, cert: await readFile(options.cert), key: await readFile(options.key), minVersion: 'TLSv1.2' }, handler) : http.createServer(config, handler);
  server.maxConnections = 32;
  server.setTimeout(6000, socket => socket.destroy());
  server.on('close', () => proxyAgent.destroy());
  await new Promise((resolve, reject) => { server.once('error', reject); server.listen(port, bind, resolve); });
  actualPort = server.address().port;
  return { server, url: `${options.cert ? 'https' : 'http'}://${bind}:${actualPort}/client/` };
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const options = {};
  const flags = { '--bind': 'bind', '--port': 'port', '--cert': 'cert', '--key': 'key', '--desktop': 'desktop', '--desktop-ca': 'desktopCA' };
  try {
    for (let i = 2; i < process.argv.length; i += 2) { const key = flags[process.argv[i]]; if (!key || !process.argv[i + 1]) throw Error('Use --bind, --port, --cert, --key, --desktop or --desktop-ca followed by a value.'); options[key] = key === 'port' ? Number(process.argv[i + 1]) : process.argv[i + 1]; }
    const { server, url } = await startCompanion(options);
    console.log(`VLC Modern Companion: ${url}`);
    for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => { server.close(); server.closeAllConnections(); });
  } catch (error) { console.error(error.message); process.exitCode = 1; }
}

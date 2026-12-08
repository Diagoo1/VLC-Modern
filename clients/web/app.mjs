import { mediaURL, secondsText, MAX_PLAYLIST_BYTES } from './catalog-core.mjs';
const byId = id => document.getElementById(id), message = byId('message'), video = byId('video');
let token = '', hls = null, objectURL = '', mediaKey = '', lastSaved = 0, offset = 0, total = 0, sequence = 0;
let pollPending = false, pollController = null, playlistController = null, currentTicket = 0;
let renderGeneration = 0, importGeneration = 0, pairGeneration = 0;
const callbacks = new Map();
const worker = new Worker('/client/catalog-worker.mjs', { type: 'module' });
function notice(value) { message.textContent = value; }
function task(data) { return new Promise((resolve, reject) => {
  if (callbacks.size >= 32) return reject(Error('The catalog is busy. Wait for the current operation.'));
  const ticket = ++sequence;
  const timeout = setTimeout(() => { callbacks.delete(ticket); reject(Error('Catalog operation timed out.')); }, 30000);
  callbacks.set(ticket, { resolve, reject, timeout });
  try { worker.postMessage({ ...data, ticket }); } catch (error) { clearTimeout(timeout); callbacks.delete(ticket); reject(error); }
}); }
worker.onmessage = ({ data }) => { const pending = callbacks.get(data.ticket); if (!pending) return; clearTimeout(pending.timeout); callbacks.delete(data.ticket); data.error ? pending.reject(Error(data.error)) : pending.resolve(data); };
worker.onerror = () => { for (const callback of callbacks.values()) { clearTimeout(callback.timeout); callback.reject(Error('Playlist worker stopped. Reload the app.')); } callbacks.clear(); };
function readStored(key) { try { return Number(localStorage.getItem('vlc-position-' + key)) || 0; } catch { return 0; } }
function savePosition() {
  if (mediaKey && Number.isFinite(video.duration) && video.duration > 0) try {
    localStorage.setItem('vlc-position-' + mediaKey, String(video.duration - video.currentTime < 10 ? 0 : video.currentTime));
    let keys; try { keys = JSON.parse(localStorage.getItem('vlc-position-index') || '[]'); } catch { keys = []; }
    if (!Array.isArray(keys)) keys = [];
    keys = [mediaKey, ...keys.filter(key => typeof key === 'string' && /^[a-f0-9]{64}$/.test(key) && key !== mediaKey)];
    for (const old of keys.slice(512)) localStorage.removeItem('vlc-position-' + old);
    localStorage.setItem('vlc-position-index', JSON.stringify(keys.slice(0, 512)));
  } catch {}
}
async function keyFor(source) { if (!crypto.subtle) return ''; const data = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(source)); return [...new Uint8Array(data)].map(x => x.toString(16).padStart(2, '0')).join(''); }
function stopLocal() { savePosition(); currentTicket++; mediaKey = ''; video.pause(); if (hls) { hls.destroy(); hls = null; } video.removeAttribute('src'); video.load(); if (objectURL) { URL.revokeObjectURL(objectURL); objectURL = ''; } }
async function playSource(source, title, localFile = null) {
  stopLocal(); const ticket = currentTicket;
  try {
    const nextKey = await keyFor(localFile ? localFile.name + ':' + localFile.size + ':' + localFile.lastModified : source);
    if (ticket !== currentTicket) return;
    mediaKey = nextKey;
    byId('nowPlaying').textContent = title || 'Network media';
    if (localFile) { objectURL = URL.createObjectURL(localFile); video.src = objectURL; }
    else {
      const url = mediaURL(source);
      if ((byId('forceHLS').checked || /\.m3u8(?:$|[?#])/i.test(url)) && !video.canPlayType('application/vnd.apple.mpegurl') && window.Hls?.isSupported()) {
        hls = new window.Hls({ enableWorker: true, maxBufferLength: 20, maxMaxBufferLength: 40, backBufferLength: 10, maxBufferSize: 24 * 1024 * 1024, capLevelToPlayerSize: true });
        hls.on(window.Hls.Events.ERROR, (_event, data) => { if (data.fatal && ticket === currentTicket) notice('This HLS source could not be played. Check browser codec support, source access and CORS.'); });
        hls.loadSource(url); hls.attachMedia(video);
      } else video.src = url;
    }
    try { await video.play(); } catch { if (ticket === currentTicket) notice('Press Play to start media on this device.'); }
  } catch (error) { if (ticket === currentTicket) notice(error.message); }
}
video.addEventListener('loadedmetadata', () => { const saved = readStored(mediaKey); if (Number.isFinite(video.duration) && saved > 5 && saved < video.duration - 10) video.currentTime = saved; });
video.addEventListener('timeupdate', () => { if (performance.now() - lastSaved > 5000) { savePosition(); lastSaved = performance.now(); } });
video.addEventListener('error', () => notice('The browser could not decode or access this media. Try a compatible source or the desktop player.'));
video.addEventListener('ended', savePosition);
byId('stopLocal').onclick = stopLocal;
byId('playLocal').onclick = () => video.paused ? video.play().catch(() => notice('Playback was not allowed.')) : video.pause();
byId('backLocal').onclick = () => { if (Number.isFinite(video.duration)) video.currentTime = Math.max(0, video.currentTime - 10); };
byId('forwardLocal').onclick = () => { if (Number.isFinite(video.duration)) video.currentTime = Math.min(video.duration, video.currentTime + 10); };
byId('fullLocal').onclick = () => video.requestFullscreen?.().catch(() => notice('Fullscreen is unavailable.'));
byId('pip').onclick = () => video.requestPictureInPicture?.().catch(() => notice('Picture in picture is unavailable.'));
byId('mediaFile').onchange = event => { const file = event.target.files[0]; if (file) playSource('', file.name, file); };
async function render() {
  const wantedOffset = offset, ticket = ++renderGeneration;
  const { page } = await task({ type: 'page', query: byId('search').value, group: byId('group').value, offset });
  if (ticket !== renderGeneration) return;
  total = page.count; byId('count').textContent = `${total} items · page ${Math.floor(wantedOffset / 100) + 1}`;
  const fragment = document.createDocumentFragment();
  for (const item of page.items) { const button = document.createElement('button'); button.textContent = item.title + (item.group ? ' · ' + item.group : ''); button.onclick = () => playSource(item.url, item.title); fragment.append(button); }
  byId('catalog').replaceChildren(fragment); byId('previousPage').disabled = offset === 0; byId('nextPage').disabled = offset + page.items.length >= total;
}
async function loadPlaylist(text, base, generation) {
  if (generation !== importGeneration) return;
  renderGeneration++;
  const data = await task({ type: 'load', text, base });
  if (generation !== importGeneration) return;
  offset = 0;
  byId('group').replaceChildren(new Option('All groups', ''), ...data.groups.filter(Boolean).map(group => new Option(group, group)));
  await render(); notice(`${data.count} entries imported for this session.`);
}
byId('playlistFile').onchange = async event => {
  const file = event.target.files[0]; if (!file) return;
  const generation = ++importGeneration; renderGeneration++; playlistController?.abort();
  try { if (file.size > MAX_PLAYLIST_BYTES) throw Error('Playlist exceeds 16 MiB'); await loadPlaylist(await file.text(), undefined, generation); }
  catch (error) { if (generation === importGeneration) notice(error.message); }
};
byId('openURL').onsubmit = async event => {
  event.preventDefault(); try {
    const url = mediaURL(byId('url').value.trim());
    if (!byId('isPlaylist').checked) { await playSource(url, 'Network media'); return; }
    const generation = ++importGeneration; renderGeneration++;
    playlistController?.abort(); const controller = new AbortController(); playlistController = controller;
    const timeout = setTimeout(() => controller.abort(), 12000);
    try {
      const response = await fetch(url, { signal: controller.signal, credentials: 'omit', cache: 'no-store' });
      if (!response.ok || !response.body) throw Error('Playlist request failed');
      const reader = response.body.getReader(); let size = 0; const chunks = [];
      for (;;) { const { value, done } = await reader.read(); if (done) break; size += value.byteLength; if (size > MAX_PLAYLIST_BYTES) { await reader.cancel(); throw Error('Playlist exceeds 16 MiB'); } chunks.push(value); }
      const bytes = new Uint8Array(size); let cursor = 0; for (const chunk of chunks) { bytes.set(chunk, cursor); cursor += chunk.length; }
      await loadPlaylist(new TextDecoder('utf-8', { fatal: true }).decode(bytes), response.url, generation);
    } finally { clearTimeout(timeout); if (playlistController === controller) playlistController = null; }
  } catch (error) { notice(error.name === 'AbortError' ? 'Playlist request cancelled or timed out.' : error.message); }
};
let searchTimer; byId('search').oninput = () => { clearTimeout(searchTimer); searchTimer = setTimeout(() => { offset = 0; render().catch(error => notice(error.message)); }, 150); };
byId('group').onchange = () => { offset = 0; render().catch(error => notice(error.message)); };
byId('previousPage').onclick = () => { offset = Math.max(0, offset - 100); render().catch(error => notice(error.message)); };
byId('nextPage').onclick = () => { if (offset + 100 < total) { offset += 100; render().catch(error => notice(error.message)); } };
byId('clearCatalog').onclick = async () => { try { const generation = ++importGeneration; renderGeneration++; playlistController?.abort(); await task({ type: 'clear' }); if (generation !== importGeneration) return; offset = 0; byId('group').replaceChildren(new Option('All groups', '')); await render(); } catch (error) { notice(error.message); } };
async function request(path, method = 'GET', signal) {
  const controller = signal ? null : new AbortController();
  const timeout = controller ? setTimeout(() => controller.abort(), 4000) : null;
  try { const response = await fetch(path, { method, signal: signal || controller.signal, cache: 'no-store', credentials: 'omit', headers: { 'X-VLC-Remote': token } }); if (!response.ok) throw Error('Desktop pairing expired or request was limited.'); return await response.json(); }
  finally { if (timeout) clearTimeout(timeout); }
}
async function refresh() {
  if (!token || pollPending || document.hidden) return; const generation = pairGeneration; pollPending = true; pollController = new AbortController(); const timeout = setTimeout(() => pollController?.abort(), 4000);
  try { const data = await request('/api/status', 'GET', pollController.signal); if (generation !== pairGeneration) return; byId('remoteTitle').textContent = `${data.title} · ${data.state} · ${secondsText(data.position / 1000)} / ${secondsText(data.duration / 1000)} · volume ${data.volume}%`; byId('pair').hidden = true; }
  catch (error) { if (generation === pairGeneration) { byId('pair').hidden = false; notice(error.message); } }
  finally { clearTimeout(timeout); pollPending = false; pollController = null; }
}
const fragment = location.hash.slice(1); if (/^[a-f0-9]{64}$/i.test(fragment)) token = fragment.toLowerCase(); history.replaceState(null, '', location.pathname);
byId('pair').onsubmit = event => { event.preventDefault(); const code = byId('code').value.trim(); if (!/^[a-f0-9]{64}$/i.test(code)) return notice('Use the 64-character code from the desktop pairing link.'); pairGeneration++; pollController?.abort(); token = code.toLowerCase(); byId('code').value = ''; refresh(); };
byId('disconnect').onclick = () => { pairGeneration++; token = ''; pollController?.abort(); byId('pair').hidden = false; byId('remoteTitle').textContent = 'Desktop not paired'; };
document.querySelectorAll('[data-cmd]').forEach(button => button.onclick = () => { if (!token) return notice('Pair with the desktop first.'); request('/api/cmd?c=' + button.dataset.cmd, 'POST').then(refresh).catch(error => notice(error.message)); });
function tab(watch) { byId('watch').hidden = !watch; byId('remote').hidden = watch; byId('remoteTab').setAttribute('aria-pressed', String(!watch)); byId('watchTab').setAttribute('aria-pressed', String(watch)); }
byId('watchTab').onclick = () => tab(true); byId('remoteTab').onclick = () => tab(false);
document.addEventListener('keydown', event => {
  if (!['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(event.key) || ['INPUT', 'SELECT', 'VIDEO'].includes(document.activeElement?.tagName)) return;
  const controls = [...document.querySelectorAll('button:not([disabled]), input, select')].filter(element => element.getClientRects().length);
  const current = controls.indexOf(document.activeElement), next = event.key === 'ArrowLeft' || event.key === 'ArrowUp' ? -1 : 1;
  if (controls.length) { event.preventDefault(); controls[(Math.max(0, current) + next + controls.length) % controls.length].focus(); }
});
if ('mediaSession' in navigator) { for (const [action, callback] of [['play', () => video.play().catch(() => notice('Press Play to start media on this device.'))], ['pause', () => video.pause()], ['seekbackward', () => byId('backLocal').click()], ['seekforward', () => byId('forwardLocal').click()]]) try { navigator.mediaSession.setActionHandler(action, callback); } catch {} }
let installEvent; window.addEventListener('beforeinstallprompt', event => { event.preventDefault(); installEvent = event; byId('install').hidden = false; }); byId('install').onclick = async () => { if (installEvent) await installEvent.prompt(); installEvent = null; byId('install').hidden = true; };
if (window.isSecureContext && 'serviceWorker' in navigator) navigator.serviceWorker.register('/client/sw.js', { scope: '/client/' }).catch(() => notice('Offline app installation is unavailable; playback remains available.'));
window.addEventListener('pagehide', () => { savePosition(); pollController?.abort(); playlistController?.abort(); });
setInterval(refresh, 1500); refresh();

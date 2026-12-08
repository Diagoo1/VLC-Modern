export const MAX_PLAYLIST_BYTES = 16 * 1024 * 1024;
export const MAX_PLAYLIST_ITEMS = 50000;

export function mediaURL(value, base) {
  if (typeof value !== 'string' || value.length > 8192 || /[\u0000-\u001f\u007f]/.test(value)) throw Error('Invalid media URL');
  const url = new URL(value, base);
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password) throw Error('Use an HTTP(S) source without embedded browser login credentials');
  return url.href;
}

export function parsePlaylist(text, base) {
  if (typeof text !== 'string' || text.length > MAX_PLAYLIST_BYTES || new TextEncoder().encode(text).length > MAX_PLAYLIST_BYTES) throw Error('Playlist exceeds the 16 MiB client limit');
  const lines = text.replace(/^\uFEFF/, '').split(/\r?\n/);
  if (lines.some(line => /^#EXT-X-(?:TARGETDURATION|STREAM-INF|MEDIA-SEQUENCE|I-FRAME-STREAM-INF|PART-INF):/.test(line.trim()))) throw Error('This is an HLS media playlist. Open it as a stream, without channel import.');
  const items = []; let info = null;
  for (const raw of lines) {
    const line = raw.trim();
    if (line.length > 16384) throw Error('Playlist contains an oversized line');
    if (line.startsWith('#EXTINF:')) {
      let quoted = false, comma = -1;
      for (let i = 0; i < line.length; i++) { if (line[i] === '"') quoted = !quoted; else if (line[i] === ',' && !quoted) { comma = i; break; } }
      const attribute = key => line.match(new RegExp('(?:^|\\s)' + key + '="([^"\\r\\n]{0,512})"', 'i'))?.[1] || '';
      info = { title: (comma >= 0 ? line.slice(comma + 1) : attribute('tvg-name')).slice(0, 512), group: attribute('group-title'), epg: attribute('tvg-id') };
      continue;
    }
    if (!line || line.startsWith('#')) continue;
    let url; try { url = mediaURL(line, base); } catch { info = null; continue; }
    if (items.length >= MAX_PLAYLIST_ITEMS) throw Error('This client supports 50,000 entries per imported playlist. Use the desktop catalog for larger libraries.');
    const title = info?.title || 'Media ' + (items.length + 1);
    items.push({ id: items.length, title, group: info?.group || '', epg: info?.epg || '', url, search: (title + ' ' + (info?.group || '')).toLocaleLowerCase() });
    info = null;
  }
  return items;
}

export function pageItems(items, query = '', group = '', offset = 0, pageSize = 100) {
  query = String(query).slice(0, 256).toLocaleLowerCase();
  offset = Math.max(0, Math.min(Number.isSafeInteger(offset) ? offset : 0, MAX_PLAYLIST_ITEMS));
  pageSize = Math.max(1, Math.min(Number.isSafeInteger(pageSize) ? pageSize : 100, 150));
  let count = 0; const page = [];
  for (const item of items) {
    if ((group && item.group !== group) || (query && !item.search.includes(query))) continue;
    if (count >= offset && page.length < pageSize) page.push(item);
    count++;
  }
  return { count, offset, items: page };
}

export function secondsText(value) {
  if (!Number.isFinite(value) || value < 0) return 'Live';
  const total = Math.floor(value), seconds = String(total % 60).padStart(2, '0');
  return Math.floor(total / 60) + ':' + seconds;
}

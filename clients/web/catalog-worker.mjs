import { parsePlaylist, pageItems } from './catalog-core.mjs';
let entries = [];
self.onmessage = event => {
  const data = event.data;
  try {
    if (data.type === 'load') {
      entries = parsePlaylist(data.text, data.base);
      self.postMessage({ ticket: data.ticket, count: entries.length, groups: [...new Set(entries.map(x => x.group))].sort().slice(0, 4096) });
    } else if (data.type === 'page') {
      self.postMessage({ ticket: data.ticket, page: pageItems(entries, data.query, data.group, data.offset) });
    } else if (data.type === 'clear') {
      entries = []; self.postMessage({ ticket: data.ticket, count: 0, groups: [] });
    } else throw Error('Unknown catalog operation');
  } catch (error) { self.postMessage({ ticket: data.ticket, error: String(error.message).slice(0, 300) }); }
};

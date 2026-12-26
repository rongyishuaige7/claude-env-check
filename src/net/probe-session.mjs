import { requestUrl } from './http-client.mjs';

// Scoped to one report. Never share results across routes, address families or watch ticks.
export function createProbeSession({ full, offline, allowTunDirect = false, timeoutMs }, send = requestUrl) {
  const metadata = new Map();
  const refused = new Set();

  return async (url, opts = {}) => {
    const { proxyUrl, family, method = 'GET' } = opts;
    if (offline || (!proxyUrl && !full && !allowTunDirect)) throw new Error('Probe not permitted in this mode');
    const route = proxyUrl || 'direct-v' + (family || 4);
    if (refused.has(route)) throw new Error('ECONNREFUSED');
    const key = JSON.stringify([route, url]);
    const cacheable = method === 'GET' && /^https:\/\/(?:ipwho\.is|ipinfo\.io)\/(?:\d|[a-f0-9]*:)/i.test(url);
    if (cacheable && metadata.has(key)) return metadata.get(key);

    const budget = opts.timeoutMs || timeoutMs;
    const effectiveOpts = !proxyUrl && family !== 6
      ? { ...opts, family: 4, timeoutMs: budget }
      : { ...opts, timeoutMs: budget };
    try {
      const response = await send(url, effectiveOpts);
      if (cacheable && response.statusCode === 200) metadata.set(key, response);
      return response;
    } catch (err) {
      if (proxyUrl && /ECONNREFUSED|proxy CONNECT failed with HTTP 407|SOCKS5 username/i.test([err.code, err.message].join(' '))) {
        refused.add(route);
      }
      throw err;
    }
  };
}

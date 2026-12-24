import net from 'node:net';
import tls from 'node:tls';
import http from 'node:http';
import https from 'node:https';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const pkg = require('../../package.json');

const DEFAULT_TIMEOUT_MS = 6000;
const MAX_BODY_BYTES = 256 * 1024;
const USER_AGENT = `claude-env-check/${pkg.version}`;

function safeDecodeURIComponent(value) {
  if (!value) return '';
  try {
    return decodeURIComponent(value);
  } catch {
    return value;
  }
}

export function stripIpv6Brackets(hostname) {
  if (!hostname || typeof hostname !== 'string') return '';
  return hostname.replace(/^\[|\]$/g, '');
}

function formatHostPort(hostname, port) {
  const bare = stripIpv6Brackets(hostname);
  return bare.includes(':') ? `[${bare}]:${port}` : `${bare}:${port}`;
}

export function parseProxyUrl(rawProxyUrl) {
  if (!rawProxyUrl || typeof rawProxyUrl !== 'string') {
    throw new Error('Invalid proxy URL');
  }
  const trimmed = rawProxyUrl.trim();
  const hasExplicitScheme = /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(trimmed);
  const candidate = hasExplicitScheme ? trimmed : `http://${trimmed}`;
  return new URL(candidate);
}

function normalizePort(urlObj) {
  if (urlObj.port) return Number(urlObj.port);
  if (urlObj.protocol === 'https:') return 443;
  if (urlObj.protocol === 'http:') return 80;
  if (urlObj.protocol.startsWith('socks')) return 1080;
  return 80;
}

function connectSocket({ host, port, family, timeoutMs }) {
  return new Promise((resolve, reject) => {
    const bareHost = stripIpv6Brackets(host);
    const opts = { host: bareHost, port };
    if (family === 4 || family === 6) opts.family = family;
    const socket = net.connect(opts);
    let settled = false;

    const settle = (err, value) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      if (err) reject(err);
      else resolve(value);
    };

    const onError = (err) => settle(err);

    const timer = setTimeout(() => {
      const err = new Error(`TCP connect timeout (${timeoutMs}ms)`);
      settle(err);
      socket.destroy(err);
    }, timeoutMs);

    socket.on('error', onError);

    socket.once('connect', () => {
      socket.off('error', onError);
      settle(null, socket);
    });
  });
}

function connectTlsOverSocket({ socket, servername, rejectUnauthorized, timeoutMs }) {
  return new Promise((resolve, reject) => {
    let settled = false;
    const bareServername = stripIpv6Brackets(servername);
    const tlsOpts = {
      socket,
      rejectUnauthorized,
    };
    // RFC 6066 forbids IP literals in TLS SNI
    if (bareServername && net.isIP(bareServername) === 0) {
      tlsOpts.servername = bareServername;
    }

    const tlsSocket = tls.connect(tlsOpts);

    const settle = (err, value) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      if (err) reject(err);
      else resolve(value);
    };

    const onError = (err) => settle(err);

    const timer = setTimeout(() => {
      const err = new Error(`TLS handshake timeout (${timeoutMs}ms)`);
      settle(err);
      tlsSocket.destroy(err);
    }, timeoutMs);

    tlsSocket.on('error', onError);

    tlsSocket.once('secureConnect', () => {
      tlsSocket.off('error', onError);
      settle(null, tlsSocket);
    });
  });
}

function openHttpConnectTunnel({ proxyUrlObj, targetHost, targetPort, timeoutMs }) {
  return new Promise((resolve, reject) => {
    const proxyPort = normalizePort(proxyUrlObj);
    const isHttpsProxy = proxyUrlObj.protocol === 'https:';
    const transport = isHttpsProxy ? https : http;
    const authority = formatHostPort(targetHost, targetPort);

    const headers = {
      Host: authority,
      'User-Agent': USER_AGENT,
    };

    if (proxyUrlObj.username || proxyUrlObj.password) {
      const creds = `${safeDecodeURIComponent(proxyUrlObj.username)}:${safeDecodeURIComponent(proxyUrlObj.password)}`;
      headers['Proxy-Authorization'] = `Basic ${Buffer.from(creds).toString('base64')}`;
    }

    let settled = false;
    const settle = (err, value) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      if (err) reject(err);
      else resolve(value);
    };

    const req = transport.request({
      host: stripIpv6Brackets(proxyUrlObj.hostname),
      port: proxyPort,
      method: 'CONNECT',
      path: authority,
      headers,
      agent: false,
    });

    const timer = setTimeout(() => {
      const err = new Error(`HTTP proxy CONNECT timeout (${timeoutMs}ms)`);
      settle(err);
      req.destroy(err);
    }, timeoutMs);

    req.on('error', (err) => settle(err));

    req.once('connect', (res, socket, head) => {
      if (settled) {
        socket.destroy();
        return;
      }
      if (res.statusCode !== 200) {
        socket.destroy();
        settle(new Error(`Proxy CONNECT failed with HTTP ${res.statusCode}`));
        return;
      }
      if (head && head.length > 0) {
        socket.unshift(head);
      }
      settle(null, socket);
    });

    req.end();
  });
}

function performHttpViaProxy({ proxyUrlObj, urlObj, method, headers, timeoutMs }) {
  return new Promise((resolve, reject) => {
    let settled = false;
    const proxyPort = normalizePort(proxyUrlObj);
    const transport = proxyUrlObj.protocol === 'https:' ? https : http;

    const reqHeaders = {
      Host: urlObj.host,
      'User-Agent': USER_AGENT,
      Accept: 'application/json, text/plain;q=0.9, */*;q=0.8',
      Connection: 'close',
      'Proxy-Connection': 'close',
      ...headers,
    };

    if (proxyUrlObj.username || proxyUrlObj.password) {
      const creds = `${safeDecodeURIComponent(proxyUrlObj.username)}:${safeDecodeURIComponent(proxyUrlObj.password)}`;
      reqHeaders['Proxy-Authorization'] = `Basic ${Buffer.from(creds).toString('base64')}`;
    }

    const settle = (err, value) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      if (err) reject(err);
      else resolve(value);
    };

    const req = transport.request({
      host: stripIpv6Brackets(proxyUrlObj.hostname),
      port: proxyPort,
      method,
      path: urlObj.toString(),
      headers: reqHeaders,
      agent: false,
    });

    const timer = setTimeout(() => {
      const err = new Error(`HTTP proxy request timeout (${timeoutMs}ms)`);
      settle(err);
      req.destroy(err);
    }, timeoutMs);

    req.on('error', (err) => settle(err));

    req.once('response', (res) => {
      const chunks = [];
      let total = 0;

      res.on('data', (chunk) => {
        if (total < MAX_BODY_BYTES) {
          const remaining = MAX_BODY_BYTES - total;
          chunks.push(chunk.length > remaining ? chunk.subarray(0, remaining) : chunk);
          total += Math.min(chunk.length, remaining);
        }
      });

      res.once('end', () => {
        settle(null, {
          statusCode: res.statusCode ?? 0,
          headers: res.headers,
          body: Buffer.concat(chunks).toString('utf8'),
          remoteAddress: res.socket?.remoteAddress || null,
        });
      });

      res.on('error', (err) => settle(err));

      res.once('close', () => {
        if (!settled && !res.complete) {
          settle(new Error('HTTP proxy response closed prematurely'));
        }
      });
    });

    req.end();
  });
}

function readExact(socket, length, timeoutMs) {
  return new Promise((resolve, reject) => {
    if (length === 0) {
      resolve(Buffer.alloc(0));
      return;
    }

    const chunks = [];
    let total = 0;
    let settled = false;

    const cleanup = () => {
      clearTimeout(timer);
      socket.off('readable', onReadable);
      socket.off('error', onError);
      socket.off('end', onClose);
      socket.off('close', onClose);
    };

    const finish = (err, buf) => {
      if (settled) return;
      settled = true;
      cleanup();
      if (err) reject(err);
      else resolve(buf);
    };

    const timer = setTimeout(() => {
      finish(new Error(`SOCKS5 handshake timeout (${timeoutMs}ms)`));
    }, timeoutMs);

    const onReadable = () => {
      while (total < length) {
        const needed = length - total;
        const chunk = socket.read(needed) || socket.read();
        if (!chunk) break;
        if (chunk.length > needed) {
          chunks.push(chunk.subarray(0, needed));
          socket.unshift(chunk.subarray(needed));
          total += needed;
        } else {
          chunks.push(chunk);
          total += chunk.length;
        }
      }
      if (total >= length) {
        finish(null, Buffer.concat(chunks, length));
      }
    };

    const onError = (err) => finish(err);
    const onClose = () => finish(new Error('SOCKS5 socket closed unexpectedly'));

    socket.on('readable', onReadable);
    socket.once('error', onError);
    socket.once('end', onClose);
    socket.once('close', onClose);

    // Drain any already-buffered bytes immediately
    onReadable();
  });
}

async function openSocks5Tunnel({ proxyUrlObj, targetHost, targetPort, remainingTimeoutMs }) {
  const proxyPort = normalizePort(proxyUrlObj);
  const socket = await connectSocket({
    host: stripIpv6Brackets(proxyUrlObj.hostname),
    port: proxyPort,
    timeoutMs: remainingTimeoutMs(),
  });

  try {
    const hasAuth = Boolean(proxyUrlObj.username || proxyUrlObj.password);
    const methods = hasAuth ? Buffer.from([0x05, 0x02, 0x00, 0x02]) : Buffer.from([0x05, 0x01, 0x00]);
    socket.write(methods);

    const greeting = await readExact(socket, 2, remainingTimeoutMs());
    if (greeting[0] !== 0x05) {
      throw new Error(`Invalid SOCKS version: ${greeting[0]}`);
    }
    if (greeting[1] === 0xff) {
      throw new Error('SOCKS5 proxy rejected authentication methods');
    }
    if (greeting[1] !== 0x00 && greeting[1] !== 0x02) {
      throw new Error(`Unsupported SOCKS5 auth method: 0x${greeting[1].toString(16)}`);
    }

    if (greeting[1] === 0x02) {
      const userBuf = Buffer.from(safeDecodeURIComponent(proxyUrlObj.username || ''), 'utf8');
      const passBuf = Buffer.from(safeDecodeURIComponent(proxyUrlObj.password || ''), 'utf8');
      if (userBuf.length > 255 || passBuf.length > 255) {
        throw new Error('SOCKS5 credentials exceed 255-byte RFC 1929 limit');
      }
      const authReq = Buffer.concat([
        Buffer.from([0x01, userBuf.length]),
        userBuf,
        Buffer.from([passBuf.length]),
        passBuf,
      ]);
      socket.write(authReq);
      const authRes = await readExact(socket, 2, remainingTimeoutMs());
      if (authRes[1] !== 0x00) {
        throw new Error('SOCKS5 username/password authentication failed');
      }
    }

    const bareTarget = stripIpv6Brackets(targetHost);
    const portBuf = Buffer.allocUnsafe(2);
    portBuf.writeUInt16BE(targetPort, 0);

    let addrPart;
    if (net.isIPv4(bareTarget)) {
      addrPart = Buffer.from([0x01, ...bareTarget.split('.').map(Number)]);
    } else {
      // ATYP=0x03 (domain name) avoids local DNS leaks for socks5/socks5h
      const hostBuf = Buffer.from(bareTarget, 'utf8');
      if (hostBuf.length > 255) {
        throw new Error('Target hostname too long for SOCKS5');
      }
      addrPart = Buffer.concat([Buffer.from([0x03, hostBuf.length]), hostBuf]);
    }

    const connectReq = Buffer.concat([
      Buffer.from([0x05, 0x01, 0x00]),
      addrPart,
      portBuf,
    ]);
    socket.write(connectReq);

    const head = await readExact(socket, 4, remainingTimeoutMs());
    if (head[1] !== 0x00) {
      throw new Error(`SOCKS5 CONNECT failed with reply code 0x${head[1].toString(16)}`);
    }

    const atyp = head[3];
    if (atyp === 0x01) {
      await readExact(socket, 6, remainingTimeoutMs());
    } else if (atyp === 0x03) {
      const lenBuf = await readExact(socket, 1, remainingTimeoutMs());
      await readExact(socket, lenBuf[0] + 2, remainingTimeoutMs());
    } else if (atyp === 0x04) {
      await readExact(socket, 18, remainingTimeoutMs());
    } else {
      throw new Error(`Unsupported SOCKS5 address type: 0x${atyp.toString(16)}`);
    }

    return socket;
  } catch (err) {
    socket.destroy();
    throw err;
  }
}

function performHttpOverStream({ stream, urlObj, method, headers, timeoutMs }) {
  return new Promise((resolve, reject) => {
    let settled = false;
    const reqHeaders = {
      Host: urlObj.host,
      'User-Agent': USER_AGENT,
      Accept: 'application/json, text/plain;q=0.9, */*;q=0.8',
      Connection: 'close',
      ...headers,
    };

    const settle = (err, value) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      if (err) reject(err);
      else resolve(value);
    };

    const transport = urlObj.protocol === 'https:' ? https : http;
    const req = transport.request({
      host: stripIpv6Brackets(urlObj.hostname),
      port: normalizePort(urlObj),
      // agent:false creates a new Agent and bypasses the supplied tunnel.
      createConnection: () => stream,
      method,
      path: `${urlObj.pathname}${urlObj.search}`,
      headers: reqHeaders,
    });

    const timer = setTimeout(() => {
      const err = new Error(`HTTP request timeout (${timeoutMs}ms)`);
      settle(err);
      req.destroy(err);
    }, timeoutMs);

    req.on('error', (err) => settle(err));

    req.once('response', (res) => {
      const chunks = [];
      let total = 0;

      res.on('data', (chunk) => {
        if (total < MAX_BODY_BYTES) {
          const remaining = MAX_BODY_BYTES - total;
          chunks.push(chunk.length > remaining ? chunk.subarray(0, remaining) : chunk);
          total += Math.min(chunk.length, remaining);
        }
      });

      res.once('end', () => {
        settle(null, {
          statusCode: res.statusCode ?? 0,
          headers: res.headers,
          body: Buffer.concat(chunks).toString('utf8'),
        });
      });

      res.on('error', (err) => settle(err));

      res.once('close', () => {
        if (!settled && !res.complete) {
          settle(new Error('HTTP response closed prematurely'));
        }
      });
    });

    req.end();
  });
}

/**
 * Perform an HTTP/HTTPS request directly (optionally pinned to IPv4/IPv6) or through an HTTP/HTTPS/SOCKS5 proxy.
 * @param {string} url
 * @param {{
 *   method?: 'GET' | 'HEAD',
 *   headers?: Record<string, string>,
 *   proxyUrl?: string | null,
 *   family?: 4 | 6,
 *   timeoutMs?: number,
 *   rejectUnauthorized?: boolean,
 * }} [options]
 */
export async function requestUrl(url, options = {}) {
  const {
    method = 'GET',
    headers = {},
    proxyUrl = null,
    family,
    timeoutMs = DEFAULT_TIMEOUT_MS,
    rejectUnauthorized = true,
  } = options;

  const urlObj = new URL(url);
  const targetPort = normalizePort(urlObj);
  const start = performance.now();
  const deadline = start + timeoutMs;
  const remainingTimeoutMs = () => {
    const rem = Math.ceil(deadline - performance.now());
    if (rem <= 0) {
      throw new Error(`Request timeout (${timeoutMs}ms)`);
    }
    return rem;
  };

  let rawSocket = null;
  let stream = null;
  let remoteAddress = null;
  let tlsAuthorized = null;

  try {
    if (proxyUrl) {
      const proxyUrlObj = parseProxyUrl(proxyUrl);
      if (proxyUrlObj.protocol === 'http:' || proxyUrlObj.protocol === 'https:') {
        // Plaintext HTTP targets use standard absolute-URI proxy requests instead of CONNECT :80
        if (urlObj.protocol === 'http:') {
          const res = await performHttpViaProxy({
            proxyUrlObj,
            urlObj,
            method,
            headers,
            timeoutMs: remainingTimeoutMs(),
          });
          return {
            statusCode: res.statusCode,
            headers: res.headers,
            body: res.body,
            timingMs: Math.round(performance.now() - start),
            remoteAddress: res.remoteAddress,
            tlsAuthorized: null,
          };
        }
        rawSocket = await openHttpConnectTunnel({
          proxyUrlObj,
          targetHost: urlObj.hostname,
          targetPort,
          timeoutMs: remainingTimeoutMs(),
        });
      } else if (
        proxyUrlObj.protocol === 'socks5:' ||
        proxyUrlObj.protocol === 'socks5h:' ||
        proxyUrlObj.protocol === 'socks:'
      ) {
        rawSocket = await openSocks5Tunnel({
          proxyUrlObj,
          targetHost: urlObj.hostname,
          targetPort,
          remainingTimeoutMs,
        });
      } else {
        throw new Error(`Unsupported proxy protocol: ${proxyUrlObj.protocol}`);
      }
    } else {
      rawSocket = await connectSocket({
        host: urlObj.hostname,
        port: targetPort,
        family,
        timeoutMs: remainingTimeoutMs(),
      });
    }

    remoteAddress = rawSocket.remoteAddress || null;

    if (urlObj.protocol === 'https:') {
      stream = await connectTlsOverSocket({
        socket: rawSocket,
        servername: urlObj.hostname,
        rejectUnauthorized,
        timeoutMs: remainingTimeoutMs(),
      });
      tlsAuthorized = Boolean(stream.authorized);
    } else {
      stream = rawSocket;
    }

    const res = await performHttpOverStream({
      stream,
      urlObj,
      method,
      headers,
      timeoutMs: remainingTimeoutMs(),
    });

    return {
      ...res,
      timingMs: Math.round(performance.now() - start),
      remoteAddress,
      tlsAuthorized,
    };
  } finally {
    if (stream && !stream.destroyed) stream.destroy();
    if (rawSocket && !rawSocket.destroyed) rawSocket.destroy();
  }
}

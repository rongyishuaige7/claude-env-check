import net from 'node:net';
import tls from 'node:tls';
import http from 'node:http';
import https from 'node:https';

const DEFAULT_TIMEOUT_MS = 6000;
const MAX_BODY_BYTES = 256 * 1024;
const USER_AGENT = 'claude-env-check/0.2.0';

function normalizePort(urlObj) {
  if (urlObj.port) return Number(urlObj.port);
  if (urlObj.protocol === 'https:') return 443;
  if (urlObj.protocol === 'http:') return 80;
  if (urlObj.protocol.startsWith('socks')) return 1080;
  return 80;
}

function connectSocket({ host, port, family, timeoutMs }) {
  return new Promise((resolve, reject) => {
    const opts = { host, port };
    if (family === 4 || family === 6) opts.family = family;
    const socket = net.connect(opts);
    let settled = false;

    const timer = setTimeout(() => {
      if (!settled) {
        settled = true;
        socket.destroy(new Error(`TCP connect timeout (${timeoutMs}ms)`));
      }
    }, timeoutMs);

    socket.once('connect', () => {
      clearTimeout(timer);
      if (!settled) {
        settled = true;
        resolve(socket);
      }
    });

    socket.once('error', (err) => {
      clearTimeout(timer);
      if (!settled) {
        settled = true;
        reject(err);
      }
    });
  });
}

function connectTlsOverSocket({ socket, servername, rejectUnauthorized, timeoutMs }) {
  return new Promise((resolve, reject) => {
    let settled = false;
    const tlsSocket = tls.connect({
      socket,
      servername,
      rejectUnauthorized,
    });

    const timer = setTimeout(() => {
      if (!settled) {
        settled = true;
        tlsSocket.destroy(new Error(`TLS handshake timeout (${timeoutMs}ms)`));
      }
    }, timeoutMs);

    tlsSocket.once('secureConnect', () => {
      clearTimeout(timer);
      if (!settled) {
        settled = true;
        resolve(tlsSocket);
      }
    });

    tlsSocket.once('error', (err) => {
      clearTimeout(timer);
      if (!settled) {
        settled = true;
        reject(err);
      }
    });
  });
}

function openHttpConnectTunnel({ proxyUrlObj, targetHost, targetPort, timeoutMs }) {
  return new Promise((resolve, reject) => {
    const proxyPort = normalizePort(proxyUrlObj);
    const isHttpsProxy = proxyUrlObj.protocol === 'https:';
    const transport = isHttpsProxy ? https : http;

    const headers = {
      Host: `${targetHost}:${targetPort}`,
      'User-Agent': USER_AGENT,
    };

    if (proxyUrlObj.username || proxyUrlObj.password) {
      const creds = `${decodeURIComponent(proxyUrlObj.username)}:${decodeURIComponent(proxyUrlObj.password)}`;
      headers['Proxy-Authorization'] = `Basic ${Buffer.from(creds).toString('base64')}`;
    }

    let settled = false;
    const req = transport.request({
      host: proxyUrlObj.hostname,
      port: proxyPort,
      method: 'CONNECT',
      path: `${targetHost}:${targetPort}`,
      headers,
      timeout: timeoutMs,
    });

    const timer = setTimeout(() => {
      if (!settled) {
        settled = true;
        req.destroy(new Error(`HTTP proxy CONNECT timeout (${timeoutMs}ms)`));
      }
    }, timeoutMs);

    req.once('connect', (res, socket) => {
      clearTimeout(timer);
      if (settled) {
        socket.destroy();
        return;
      }
      settled = true;
      if (res.statusCode !== 200) {
        socket.destroy();
        reject(new Error(`Proxy CONNECT failed with HTTP ${res.statusCode}`));
        return;
      }
      resolve(socket);
    });

    req.once('error', (err) => {
      clearTimeout(timer);
      if (!settled) {
        settled = true;
        reject(err);
      }
    });

    req.end();
  });
}

function readExact(socket, length, timeoutMs) {
  return new Promise((resolve, reject) => {
    let chunks = [];
    let total = 0;
    let settled = false;

    const cleanup = () => {
      clearTimeout(timer);
      socket.off('data', onData);
      socket.off('error', onError);
      socket.off('close', onClose);
    };

    const timer = setTimeout(() => {
      if (!settled) {
        settled = true;
        cleanup();
        reject(new Error(`SOCKS5 handshake timeout (${timeoutMs}ms)`));
      }
    }, timeoutMs);

    const onData = (buf) => {
      chunks.push(buf);
      total += buf.length;
      if (total >= length) {
        settled = true;
        cleanup();
        const combined = Buffer.concat(chunks);
        if (combined.length > length) {
          socket.unshift(combined.subarray(length));
        }
        resolve(combined.subarray(0, length));
      }
    };

    const onError = (err) => {
      if (!settled) {
        settled = true;
        cleanup();
        reject(err);
      }
    };

    const onClose = () => {
      if (!settled) {
        settled = true;
        cleanup();
        reject(new Error('SOCKS5 socket closed unexpectedly'));
      }
    };

    socket.on('data', onData);
    socket.once('error', onError);
    socket.once('close', onClose);
  });
}

async function openSocks5Tunnel({ proxyUrlObj, targetHost, targetPort, timeoutMs }) {
  const proxyPort = normalizePort(proxyUrlObj);
  const socket = await connectSocket({
    host: proxyUrlObj.hostname,
    port: proxyPort,
    timeoutMs,
  });

  try {
    const hasAuth = Boolean(proxyUrlObj.username || proxyUrlObj.password);
    const methods = hasAuth ? Buffer.from([0x05, 0x02, 0x00, 0x02]) : Buffer.from([0x05, 0x01, 0x00]);
    socket.write(methods);

    const greeting = await readExact(socket, 2, timeoutMs);
    if (greeting[0] !== 0x05) {
      throw new Error(`Invalid SOCKS version: ${greeting[0]}`);
    }
    if (greeting[1] === 0xff) {
      throw new Error('SOCKS5 proxy rejected authentication methods');
    }

    if (greeting[1] === 0x02) {
      const userBuf = Buffer.from(decodeURIComponent(proxyUrlObj.username || ''), 'utf8');
      const passBuf = Buffer.from(decodeURIComponent(proxyUrlObj.password || ''), 'utf8');
      const authReq = Buffer.concat([
        Buffer.from([0x01, userBuf.length]),
        userBuf,
        Buffer.from([passBuf.length]),
        passBuf,
      ]);
      socket.write(authReq);
      const authRes = await readExact(socket, 2, timeoutMs);
      if (authRes[1] !== 0x00) {
        throw new Error('SOCKS5 username/password authentication failed');
      }
    }

    const hostBuf = Buffer.from(targetHost, 'utf8');
    if (hostBuf.length > 255) {
      throw new Error('Target hostname too long for SOCKS5');
    }
    const portBuf = Buffer.allocUnsafe(2);
    portBuf.writeUInt16BE(targetPort, 0);

    // ATYP=0x03 (domain name) avoids local DNS leaks for socks5/socks5h
    const connectReq = Buffer.concat([
      Buffer.from([0x05, 0x01, 0x00, 0x03, hostBuf.length]),
      hostBuf,
      portBuf,
    ]);
    socket.write(connectReq);

    const head = await readExact(socket, 4, timeoutMs);
    if (head[1] !== 0x00) {
      throw new Error(`SOCKS5 CONNECT failed with reply code 0x${head[1].toString(16)}`);
    }

    const atyp = head[3];
    if (atyp === 0x01) {
      await readExact(socket, 6, timeoutMs);
    } else if (atyp === 0x03) {
      const lenBuf = await readExact(socket, 1, timeoutMs);
      await readExact(socket, lenBuf[0] + 2, timeoutMs);
    } else if (atyp === 0x04) {
      await readExact(socket, 18, timeoutMs);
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

    const transport = urlObj.protocol === 'https:' ? https : http;
    const req = transport.request({
      createConnection: () => stream,
      method,
      path: `${urlObj.pathname}${urlObj.search}`,
      headers: reqHeaders,
      timeout: timeoutMs,
    });

    const timer = setTimeout(() => {
      if (!settled) {
        settled = true;
        req.destroy(new Error(`HTTP request timeout (${timeoutMs}ms)`));
      }
    }, timeoutMs);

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
        clearTimeout(timer);
        if (!settled) {
          settled = true;
          resolve({
            statusCode: res.statusCode ?? 0,
            headers: res.headers,
            body: Buffer.concat(chunks).toString('utf8'),
          });
        }
      });

      res.once('error', (err) => {
        clearTimeout(timer);
        if (!settled) {
          settled = true;
          reject(err);
        }
      });
    });

    req.once('error', (err) => {
      clearTimeout(timer);
      if (!settled) {
        settled = true;
        reject(err);
      }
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

  let rawSocket = null;
  let stream = null;
  let remoteAddress = null;
  let tlsAuthorized = null;

  try {
    if (proxyUrl) {
      const proxyUrlObj = new URL(proxyUrl);
      if (proxyUrlObj.protocol === 'http:' || proxyUrlObj.protocol === 'https:') {
        rawSocket = await openHttpConnectTunnel({
          proxyUrlObj,
          targetHost: urlObj.hostname,
          targetPort,
          timeoutMs,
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
          timeoutMs,
        });
      } else {
        throw new Error(`Unsupported proxy protocol: ${proxyUrlObj.protocol}`);
      }
    } else {
      rawSocket = await connectSocket({
        host: urlObj.hostname,
        port: targetPort,
        family,
        timeoutMs,
      });
    }

    remoteAddress = rawSocket.remoteAddress || null;

    if (urlObj.protocol === 'https:') {
      stream = await connectTlsOverSocket({
        socket: rawSocket,
        servername: urlObj.hostname,
        rejectUnauthorized,
        timeoutMs,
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
      timeoutMs,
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

import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import net from 'node:net';
import { createRequire } from 'node:module';
import { parseProxyUrl, requestUrl } from '../src/net/http-client.mjs';

const require = createRequire(import.meta.url);
const pkg = require('../package.json');

test('parseProxyUrl normalizes host:port strings without explicit scheme', () => {
  const p1 = parseProxyUrl('127.0.0.1:7890');
  assert.equal(p1.protocol, 'http:');
  assert.equal(p1.hostname, '127.0.0.1');
  assert.equal(p1.port, '7890');

  const p2 = parseProxyUrl('localhost:8080');
  assert.equal(p2.protocol, 'http:');
  assert.equal(p2.hostname, 'localhost');
  assert.equal(p2.port, '8080');

  const p3 = parseProxyUrl('socks5://user:pass@127.0.0.1:1080');
  assert.equal(p3.protocol, 'socks5:');
  assert.equal(p3.username, 'user');
});

test('requestUrl sends current package User-Agent and handles direct loopback HTTP requests', async () => {
  let receivedUa = '';
  const server = http.createServer((req, res) => {
    receivedUa = req.headers['user-agent'] || '';
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ ok: true }));
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();

  try {
    const res = await requestUrl(`http://127.0.0.1:${port}/hello`, { timeoutMs: 2000 });
    assert.equal(res.statusCode, 200);
    assert.deepEqual(JSON.parse(res.body), { ok: true });
    assert.equal(receivedUa, `claude-env-check/${pkg.version}`);
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
});

test('requestUrl routes plaintext HTTP over HTTP proxy via absolute-URI request (not CONNECT :80) and authenticates safely', async () => {
  let seenMethod = '';
  let seenUrl = '';
  let seenAuth = '';

  const proxy = http.createServer((req, res) => {
    seenMethod = req.method;
    seenUrl = req.url;
    seenAuth = req.headers['proxy-authorization'] || '';
    res.writeHead(200, { 'Content-Type': 'text/plain' });
    res.end('proxied-ok');
  });
  await new Promise((resolve) => proxy.listen(0, '127.0.0.1', resolve));
  const { port } = proxy.address();

  try {
    // Include literal '%' in password to verify safeDecodeURIComponent does not throw URIError
    const res = await requestUrl('http://example.test/ip', {
      proxyUrl: `http://alice:p%ZZs@127.0.0.1:${port}`,
      timeoutMs: 2000,
    });
    assert.equal(res.statusCode, 200);
    assert.equal(res.body, 'proxied-ok');
    assert.equal(seenMethod, 'GET');
    assert.equal(seenUrl, 'http://example.test/ip');
    assert.equal(seenAuth, `Basic ${Buffer.from('alice:p%ZZs').toString('base64')}`);

    // Also test schemeless proxyUrl
    const res2 = await requestUrl('http://example.test/ip2', {
      proxyUrl: `127.0.0.1:${port}`,
      timeoutMs: 2000,
    });
    assert.equal(res2.statusCode, 200);
    assert.equal(seenUrl, 'http://example.test/ip2');
  } finally {
    await new Promise((resolve) => proxy.close(resolve));
  }
});

test('requestUrl supports SOCKS5 auth handshake and rejects unsupported auth methods or oversized credentials', async () => {
  const upstream = http.createServer((req, res) => {
    res.writeHead(200, { 'Content-Type': 'text/plain' });
    res.end('socks5-ok');
  });
  await new Promise((resolve) => upstream.listen(0, '127.0.0.1', resolve));
  const upstreamPort = upstream.address().port;

  let tunneled = false;
  let authUser = '';
  let authPass = '';
  const socksServer = net.createServer((client) => {
    let stage = 0;
    let upstreamSock = null;
    client.on('data', (chunk) => {
      if (stage === 0) {
        // Require username/password auth (0x02)
        client.write(Buffer.from([0x05, 0x02]));
        stage = 1;
        return;
      }
      if (stage === 1) {
        const uLen = chunk[1];
        authUser = chunk.subarray(2, 2 + uLen).toString('utf8');
        const pLen = chunk[2 + uLen];
        authPass = chunk.subarray(3 + uLen, 3 + uLen + pLen).toString('utf8');
        client.write(Buffer.from([0x01, 0x00]));
        stage = 2;
        return;
      }
      if (stage === 2) {
        // Reply success with IPv4 127.0.0.1:0
        client.write(Buffer.from([0x05, 0x00, 0x00, 0x01, 127, 0, 0, 1, 0, 0]));
        stage = 3;
        upstreamSock = net.connect({ host: '127.0.0.1', port: upstreamPort });
        client.once('data', () => { tunneled = true; });
        client.pipe(upstreamSock);
        upstreamSock.pipe(client);
      }
    });
    client.on('close', () => {
      if (upstreamSock) upstreamSock.destroy();
    });
  });
  await new Promise((resolve) => socksServer.listen(0, '127.0.0.1', resolve));
  const socksPort = socksServer.address().port;

  const badAuthSocks = net.createServer((client) => {
    client.once('data', () => {
      client.write(Buffer.from([0x05, 0x01])); // Unsupported GSSAPI
    });
  });
  await new Promise((resolve) => badAuthSocks.listen(0, '127.0.0.1', resolve));
  const badAuthPort = badAuthSocks.address().port;

  try {
    const res = await requestUrl(`http://127.0.0.1:${upstreamPort}/socks`, {
      proxyUrl: `socks5://bob:s3cr3t@127.0.0.1:${socksPort}`,
      timeoutMs: 2000,
    });
    assert.equal(res.statusCode, 200);
    assert.equal(res.body, 'socks5-ok');
    assert.equal(tunneled, true);
    assert.equal(authUser, 'bob');
    assert.equal(authPass, 's3cr3t');

    await assert.rejects(
      requestUrl(`http://127.0.0.1:${upstreamPort}/`, {
        proxyUrl: `socks5://127.0.0.1:${badAuthPort}`,
        timeoutMs: 1000,
      }),
      /Unsupported SOCKS5 auth method/
    );

    const longUser = 'a'.repeat(260);
    await assert.rejects(
      requestUrl(`http://127.0.0.1:${upstreamPort}/`, {
        proxyUrl: `socks5://${longUser}:pw@127.0.0.1:${socksPort}`,
        timeoutMs: 1000,
      }),
      /255-byte/
    );
  } finally {
    await new Promise((resolve) => socksServer.close(resolve));
    await new Promise((resolve) => badAuthSocks.close(resolve));
    await new Promise((resolve) => upstream.close(resolve));
  }
});

test('requestUrl enforces total timeout budget across slow server, CONNECT proxy, HTTP proxy, and aborted response', async () => {
  const slowServer = http.createServer(() => {
    // Intentionally never respond
  });
  await new Promise((resolve) => slowServer.listen(0, '127.0.0.1', resolve));
  const { port: slowPort } = slowServer.address();

  const hangingSockets = new Set();
  const hangingProxy = net.createServer((sock) => {
    // Accept TCP connection, never answer CONNECT or HTTP request
    hangingSockets.add(sock);
    sock.on('close', () => hangingSockets.delete(sock));
  });
  await new Promise((resolve) => hangingProxy.listen(0, '127.0.0.1', resolve));
  const { port: hangProxyPort } = hangingProxy.address();

  const abortSockets = new Set();
  const abortServer = net.createServer((sock) => {
    abortSockets.add(sock);
    sock.on('close', () => abortSockets.delete(sock));
    sock.once('data', () => {
      // Send partial HTTP headers/body with Content-Length: 100 then abruptly destroy
      sock.write('HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nhalf');
      setTimeout(() => sock.destroy(), 20);
    });
  });
  await new Promise((resolve) => abortServer.listen(0, '127.0.0.1', resolve));
  const { port: abortPort } = abortServer.address();

  try {
    // 1) Direct HTTP response timeout (must reject promptly, never deadlock)
    const t0 = performance.now();
    await assert.rejects(
      requestUrl(`http://127.0.0.1:${slowPort}/hang`, { timeoutMs: 200 }),
      /timeout/i
    );
    assert.ok(performance.now() - t0 < 1200, 'Direct HTTP timeout took too long');

    // 2) HTTP proxy absolute-URI timeout
    const t1 = performance.now();
    await assert.rejects(
      requestUrl('http://example.test/hang', {
        proxyUrl: `http://127.0.0.1:${hangProxyPort}`,
        timeoutMs: 200,
      }),
      /timeout/i
    );
    assert.ok(performance.now() - t1 < 1200, 'HTTP proxy timeout took too long');

    // 3) HTTP proxy CONNECT tunnel timeout (HTTPS target)
    const t2 = performance.now();
    await assert.rejects(
      requestUrl('https://example.test/hang', {
        proxyUrl: `http://127.0.0.1:${hangProxyPort}`,
        timeoutMs: 200,
      }),
      /timeout/i
    );
    assert.ok(performance.now() - t2 < 1200, 'CONNECT timeout took too long');

    // 4) Premature response close mid-body must reject cleanly
    await assert.rejects(
      requestUrl(`http://127.0.0.1:${abortPort}/partial`, { timeoutMs: 1000 }),
      /(prematurely|aborted|reset|closed)/i
    );
  } finally {
    slowServer.closeAllConnections?.();
    for (const s of hangingSockets) s.destroy();
    for (const s of abortSockets) s.destroy();
    await new Promise((resolve) => slowServer.close(resolve));
    await new Promise((resolve) => hangingProxy.close(resolve));
    await new Promise((resolve) => abortServer.close(resolve));
  }
});

test('requestUrl handles IPv6 literal [::1] targets and proxies cleanly', async () => {
  const v6Server = http.createServer((req, res) => {
    res.writeHead(200, { 'Content-Type': 'text/plain' });
    res.end('v6-ok');
  });
  try {
    await new Promise((resolve, reject) => {
      v6Server.once('error', reject);
      v6Server.listen(0, '::1', resolve);
    });
  } catch {
    return; // Skip if IPv6 loopback is disabled in environment
  }
  const { port } = v6Server.address();

  try {
    const res = await requestUrl(`http://[::1]:${port}/test`, { timeoutMs: 2000 });
    assert.equal(res.statusCode, 200);
    assert.equal(res.body, 'v6-ok');

    // Also test IPv6 proxy host literal
    const resViaV6Proxy = await requestUrl('http://example.test/v6proxy', {
      proxyUrl: `http://[::1]:${port}`,
      timeoutMs: 2000,
    });
    assert.equal(resViaV6Proxy.statusCode, 200);
    assert.equal(resViaV6Proxy.body, 'v6-ok');
  } finally {
    await new Promise((resolve) => v6Server.close(resolve));
  }
});

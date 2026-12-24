import test from 'node:test';
import assert from 'node:assert/strict';
import { Duplex } from 'node:stream';
import { EventEmitter } from 'node:events';
import http from 'node:http';
import net from 'node:net';
import tls from 'node:tls';
import { requestUrl } from '../src/net/http-client.mjs';

class Wire extends Duplex {
  constructor(tag, write) {
    super();
    this.remoteAddress = tag;
    this._write = (chunk, enc, done) => {
      write(this, chunk);
      done();
    };
  }
  setTimeout() { return this; }
  setKeepAlive() { return this; }
  setNoDelay() { return this; }
  _read() {}
}

test('HTTPS bytes use the exact CONNECT, SOCKS or family-pinned socket', async (t) => {
  const writes = [];
  const deny = () => assert.fail('unexpected new socket');
  t.mock.method(net.Socket.prototype, 'connect', deny);
  t.mock.method(net, 'createConnection', deny);
  t.mock.method(net, 'connect', ({ host, family }) => {
    const socket = new Wire(host === 'proxy.invalid' ? 'socks' : family, (wire, chunk) => {
      wire.push(Buffer.from(chunk[1] === 1 && chunk.length === 3
        ? [5, 0] : [5, 0, 0, 1, 127, 0, 0, 1, 0, 0]));
    });
    queueMicrotask(() => socket.emit('connect'));
    return socket;
  });
  t.mock.method(http, 'request', ({ method }) => {
    assert.equal(method, 'CONNECT');
    const req = new EventEmitter();
    req.end = () => req.emit('connect', { statusCode: 200 }, new Wire('connect', deny));
    return req;
  });
  t.mock.method(tls, 'connect', ({ socket }) => {
    assert.ok(socket, 'TLS must wrap the established socket');
    const stream = new Wire(socket.remoteAddress, (wire, chunk) => {
      assert.match(chunk.toString(), /^GET \/probe /);
      writes.push(wire.remoteAddress);
      queueMicrotask(() => wire.push('HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok'));
    });
    stream.authorized = true;
    stream.encrypted = true;
    queueMicrotask(() => stream.emit('secureConnect'));
    return stream;
  });
  for (const options of [
    { proxyUrl: 'http://proxy.invalid:8000' },
    { proxyUrl: 'socks5h://proxy.invalid:1080' },
    { family: 4 }, { family: 6 },
  ]) {
    const result = await requestUrl('https://target.invalid/probe', options);
    assert.equal(result.body, 'ok');
    assert.equal(result.remoteAddress, writes.at(-1));
  }
  assert.deepEqual(writes, ['connect', 'socks', 4, 6]);
});

test('SOCKS negotiation cannot restart the timeout at each step', async (t) => {
  t.mock.method(net, 'connect', () => {
    const socket = new Wire('socks', (wire) => {
      setTimeout(() => wire.push(Buffer.from([5, 0, 0, 1, 0, 0, 0, 0, 0, 0].slice(0, wire.greeted ? 10 : 2))), 180);
    });
    socket.once('readable', () => { socket.greeted = true; });
    queueMicrotask(() => socket.emit('connect'));
    return socket;
  });
  await assert.rejects(requestUrl('http://target.invalid/', {
    proxyUrl: 'socks5://proxy.invalid:1080', timeoutMs: 300,
  }), /SOCKS5.*timeout/i);
});

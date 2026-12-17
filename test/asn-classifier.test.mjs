import test from 'node:test';
import assert from 'node:assert/strict';
import { classifyAsn } from '../src/data/asn-classifier.mjs';
import { classifyRegion } from '../src/data/anthropic-regions.mjs';

test('classifies major residential ISPs correctly', () => {
  assert.equal(classifyAsn({ asn: 'AS7922', org: 'Comcast Cable Communications' }).type, 'residential');
  assert.equal(classifyAsn({ asn: '4713', org: 'NTT Communications' }).type, 'residential');
  assert.equal(classifyAsn({ asn: null, org: 'ACME Fiber Broadband LLC' }).type, 'residential');
});

test('classifies cloud and VPS ASNs as datacenter', () => {
  assert.equal(classifyAsn({ asn: 'AS16509', org: 'Amazon.com, Inc.' }).type, 'datacenter');
  assert.equal(classifyAsn({ asn: 'AS24940', org: 'Hetzner Online GmbH' }).type, 'datacenter');
  assert.equal(classifyAsn({ asn: 'AS25820', org: 'IT7 Networks Inc' }).type, 'datacenter');
  assert.equal(classifyAsn({ asn: 'AS54600', org: 'PEG TECH INC' }).type, 'datacenter');
  assert.equal(classifyAsn({ asn: 'AS21859', org: 'Zenlayer Inc' }).type, 'datacenter');
  assert.equal(classifyAsn({ asn: 'AS999999', org: 'Example VPS Hosting Ltd' }).type, 'datacenter');
});

test('classifies commercial VPN providers as vpn', () => {
  assert.equal(classifyAsn({ asn: 'AS136787', org: 'Tefincom S.A.' }).type, 'vpn');
  assert.equal(classifyAsn({ asn: 'AS999998', org: 'NordVPN Exit Node' }).type, 'vpn');
  assert.equal(classifyAsn({ asn: 'AS13335', org: 'Cloudflare WARP' }).type, 'vpn');
});

test('returns unknown for unrecognized metadata without false positives', () => {
  const res = classifyAsn({ asn: 'AS64512', org: 'Local Exchange Guild' });
  assert.equal(res.type, 'unknown');
});

test('classifies Anthropic supported and unsupported regions', () => {
  assert.equal(classifyRegion('US'), 'supported');
  assert.equal(classifyRegion('jp'), 'supported');
  assert.equal(classifyRegion('CN'), 'unsupported');
  assert.equal(classifyRegion('HK'), 'unsupported');
  assert.equal(classifyRegion('RU'), 'unsupported');
  assert.equal(classifyRegion('XX'), 'unknown');
});

import test from 'node:test';
import assert from 'node:assert/strict';
import { classifyAsn } from '../src/data/asn-classifier.mjs';
import { classifyRegion } from '../src/data/anthropic-regions.mjs';

test('classifies major residential and cellular carrier ISPs correctly', () => {
  assert.equal(classifyAsn({ asn: 'AS7922', org: 'Comcast Cable Communications' }).type, 'residential');
  assert.equal(classifyAsn({ asn: '4713', org: 'NTT Communications' }).type, 'residential');
  assert.equal(classifyAsn({ asn: null, org: 'ACME Fiber Broadband LLC' }).type, 'residential');
  const cellular = classifyAsn({ asn: 'AS21928', org: 'T-Mobile USA, Inc.' });
  assert.equal(cellular.type, 'residential');
  assert.equal(cellular.subType, 'cellular');
});

test('classifies backbone transit ASNs separately from residential ISPs', () => {
  const gtt = classifyAsn({ asn: 'AS3257', org: 'GTT Communications Inc.' });
  assert.equal(gtt.type, 'transit');
  const cogent = classifyAsn({ asn: 'AS174', org: 'Cogent Communications' });
  assert.equal(cogent.type, 'transit');
  const he = classifyAsn({ asn: null, org: 'Hurricane Electric LLC' });
  assert.equal(he.type, 'transit');
});

test('classifies cloud and VPS ASNs as datacenter and flags relay VPS subType', () => {
  assert.equal(classifyAsn({ asn: 'AS16509', org: 'Amazon.com, Inc.' }).type, 'datacenter');
  assert.equal(classifyAsn({ asn: 'AS24940', org: 'Hetzner Online GmbH' }).type, 'datacenter');
  const it7 = classifyAsn({ asn: 'AS25820', org: 'IT7 Networks Inc' });
  assert.equal(it7.type, 'datacenter');
  assert.equal(it7.subType, 'relay_vps');
  assert.equal(classifyAsn({ asn: 'AS54600', org: 'PEG TECH INC' }).subType, 'relay_vps');
  assert.equal(classifyAsn({ asn: 'AS21859', org: 'Zenlayer Inc' }).type, 'datacenter');
  assert.equal(classifyAsn({ asn: 'AS199524', org: 'G-Core Labs S.A.' }).type, 'datacenter');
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

test('cloud keywords require a word boundary', () => {
  assert.equal(classifyAsn({ org: 'Example Cloudless' }).type, 'unknown');
  assert.equal(classifyAsn({ org: 'Example Cloud' }).type, 'datacenter');
});

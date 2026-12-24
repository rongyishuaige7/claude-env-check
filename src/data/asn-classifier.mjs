/**
 * Auditable ASN and organization classifier.
 * Loaded from canonical src/data/rules.json (cross-checked against check.sh & check.ps1).
 * Distinguishes Residential/Consumer ISPs vs Datacenter/VPS vs Transit vs Commercial VPN providers.
 */
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const rules = require('./rules.json');

export const DATACENTER_ASNS = new Set(rules.asns.datacenter);
export const TRANSIT_ASNS = new Set(rules.asns.transit);
export const RELAY_VPS_ASNS = new Set(rules.asns.relayVps);
export const VPN_ASNS = new Set(rules.asns.vpn);
export const CELLULAR_ASNS = new Set(rules.asns.cellular);
export const RESIDENTIAL_ASNS = new Set(rules.asns.residential);

const VPN_KEYWORDS = /\b(nordvpn|mullvad|expressvpn|surfshark|protonvpn|cyberghost|private internet access|pia vpn|windscribe|warp|cloudflare warp|tailscale|hide\.me|ipvanish)\b/i;

const TRANSIT_KEYWORDS = /\b(gtt communications|cogent|hurricane electric|arelion|level ?3)\b/i;

const DATACENTER_KEYWORDS = /\b(aws|amazon|google cloud|google llc|azure|microsoft|digitalocean|vultr|choopa|linode|akamai|hetzner|ovh|oracle|alicloud|alibaba|tencent|huawei|m247|datacamp|cdn77|bandwagon|it7|dmit|leaseweb|contabo|scaleway|racknerd|colocrossing|buyvm|frantech|peg tech|zenlayer|psychz|sharktech|multacom|hosthatch|misaka|xtom|g-core|gcore|aeza|hostinger|kamatera|upcloud|ionos|interserver|serverius|i3d|clawcloud|greencloud|spartanhost|gthost|datapacket|v\.ps|hosting|cloud|datacenter|data center|vps|colocation|colo|dedicated server|server hosting|cloudways)\b/i;

const RESIDENTIAL_KEYWORDS = /\b(residential|broadband|fiber|fibre|cable|telecom|telecommunications|wireless|mobile|comcast|xfinity|at&t|verizon|spectrum|charter|cox|ntt|kddi|softbank|singtel|starhub|british telecom|virgin media|deutsche telekom|telstra|rogers|bell canada|telus|chunghwa|chinanet|china unicom|china mobile|starlink)\b/i;

/**
 * Return true if the ASN belongs to a commonly used relay/proxy VPS provider.
 * @param {number | null} asnNumber
 */
export function isRelayDatacenterAsn(asnNumber) {
  return Boolean(asnNumber && RELAY_VPS_ASNS.has(asnNumber));
}

/**
 * Parse ASN number from strings like "AS16509" or "16509" or numbers.
 * @param {string | number | null | undefined} rawAsn
 * @returns {number | null}
 */
export function normalizeAsn(rawAsn) {
  if (typeof rawAsn === 'number' && Number.isInteger(rawAsn) && rawAsn > 0) return rawAsn;
  if (typeof rawAsn !== 'string') return null;
  const match = rawAsn.trim().match(/^(?:AS)?(\d+)/i);
  if (!match) return null;
  const num = Number(match[1]);
  return Number.isInteger(num) && num > 0 ? num : null;
}

/**
 * Classify an IP's network ownership profile.
 * @param {{ asn?: string | number | null, org?: string | null, isp?: string | null }} info
 * @returns {{
 *   type: 'residential' | 'datacenter' | 'transit' | 'vpn' | 'unknown',
 *   subType: 'relay_vps' | 'cellular' | null,
 *   confidence: 'high' | 'medium' | 'low',
 *   asnNumber: number | null,
 *   matchedRule: string
 * }}
 */
export function classifyAsn({ asn = null, org = '', isp = '' } = {}) {
  const asnNumber = normalizeAsn(asn);
  const label = `${org || ''} ${isp || ''}`.trim();

  if (label && VPN_KEYWORDS.test(label)) {
    return { type: 'vpn', subType: null, confidence: 'high', asnNumber, matchedRule: 'vpn_keyword' };
  }

  if (asnNumber && VPN_ASNS.has(asnNumber)) {
    return { type: 'vpn', subType: null, confidence: 'high', asnNumber, matchedRule: 'vpn_asn' };
  }

  if (asnNumber && RESIDENTIAL_ASNS.has(asnNumber)) {
    return {
      type: 'residential',
      subType: CELLULAR_ASNS.has(asnNumber) ? 'cellular' : null,
      confidence: 'high',
      asnNumber,
      matchedRule: 'residential_asn',
    };
  }

  if (asnNumber && TRANSIT_ASNS.has(asnNumber)) {
    return { type: 'transit', subType: null, confidence: 'high', asnNumber, matchedRule: 'transit_asn' };
  }

  if (asnNumber && DATACENTER_ASNS.has(asnNumber)) {
    return {
      type: 'datacenter',
      subType: isRelayDatacenterAsn(asnNumber) ? 'relay_vps' : null,
      confidence: 'high',
      asnNumber,
      matchedRule: 'datacenter_asn',
    };
  }

  if (label && TRANSIT_KEYWORDS.test(label)) {
    return { type: 'transit', subType: null, confidence: 'medium', asnNumber, matchedRule: 'transit_keyword' };
  }

  if (label && DATACENTER_KEYWORDS.test(label)) {
    return {
      type: 'datacenter',
      subType: isRelayDatacenterAsn(asnNumber) ? 'relay_vps' : null,
      confidence: 'medium',
      asnNumber,
      matchedRule: 'datacenter_keyword',
    };
  }

  if (label && RESIDENTIAL_KEYWORDS.test(label)) {
    return {
      type: 'residential',
      subType: /\b(wireless|mobile)\b/i.test(label) ? 'cellular' : null,
      confidence: 'medium',
      asnNumber,
      matchedRule: 'residential_keyword',
    };
  }

  return { type: 'unknown', subType: null, confidence: 'low', asnNumber, matchedRule: 'none' };
}

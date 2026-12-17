/**
 * Auditable ASN and organization classifier.
 * Distinguishes Residential/Consumer ISPs vs Datacenter/VPS vs Commercial VPN providers.
 */

export const DATACENTER_ASNS = new Set([
  16509, 14618, // Amazon AWS
  15169, 396982, // Google Cloud / Google LLC
  8075, // Microsoft Azure
  14061, // DigitalOcean
  20473, // Vultr / Choopa / Constant
  63949, // Akamai / Linode
  24940, // Hetzner
  16276, // OVH
  31898, // Oracle Cloud
  45102, // Alibaba Cloud
  132203, // Tencent Cloud
  136907, // Huawei Cloud
  9009, // M247
  212238, // Datacamp / CDN77
  60068, // Datacamp
  25820, // IT7 / BandwagonHost
  906, 54574, // DMIT
  60781, // Leaseweb NL
  28753, // Leaseweb DE
  51167, // Contabo
  12876, // Scaleway / Online SAS
  36352, // ColoCrossing / RackNerd
  13335, 209242, // Cloudflare
  46562, // Performive / Total Server Solutions
  53667, // FranTech / BuyVM
  398101, // GoDaddy / Hosting
  3223, // Voxility
  49505, // Selectel
  49981, // WorldStream
  62240, // Clouvider
  54600, // PEG TECH INC
  21859, // Zenlayer
  40676, // Psychz Networks
  46844, // Sharktech
  35916, // Multacom
  63473, // HostHatch
  917,   // Misaka Network
  3214,  // xTom
  138997, // Akari Networks
  397373, // RackNerd
  398493, // HostDare
  141039, // CloudSilk
  199524, // G-Core Labs
  202425, // IP Volume
  49544,  // i3D.net
  396356, // Maxihost / Latitude.sh
  47583,  // Hostinger
  210644, // Aeza
  50673,  // Serverius
  202053, // UpCloud
  8560,   // IONOS
  19318,  // InterServer
  36007,  // Cloud / Hosting
  46606,  // Kamatera / Unified Layer
  139341, // Alibaba SG
  140061, // ClawCloud
  209588, // Fly.io
  204957, // GreenCloud
  62563,  // GTHost
  213230, // Hetzner FI
  398324, // Censys
]);

export const TRANSIT_ASNS = new Set([
  3257, // GTT Communications
  174,  // Cogent Communications
  6939, // Hurricane Electric
  1299, // Arelion / Telia Carrier
  2914, // NTT America / Gin
  6453, // TATA Communications
  3356, // Lumen / Level3
]);

export const RELAY_VPS_ASNS = new Set([
  25820, // IT7 / BandwagonHost
  906, 54574, // DMIT
  54600, // PEG TECH INC
  20473, // Vultr / Choopa / Constant
  14061, // DigitalOcean
  16509, // Amazon AWS
]);

export const VPN_ASNS = new Set([
  136787, // Tefincom / NordVPN
  209103, // Mullvad / 31173 Services
  39351, // 31173 Services AB (Mullvad)
  212238, // Proton / Datacamp VPN nodes (also datacenter)
  206092, // CyberGhost
  40021, // ExpressVPN / Choopa range
]);

export const CELLULAR_ASNS = new Set([
  21928, // T-Mobile US
  20057, // AT&T Mobility
  22394, // Verizon Wireless
]);

export const RESIDENTIAL_ASNS = new Set([
  7922, 33659, 7015, // Comcast / Xfinity
  7018, // AT&T
  701, // Verizon
  20115, 10796, 11351, 11427, 20001, // Charter / Spectrum
  22773, // Cox
  209, // CenturyLink / Lumen Consumer
  5650, // Frontier
  6128, // Optimum / Cablevision
  21928, // T-Mobile US
  20057, // AT&T Mobility
  22394, // Verizon Wireless
  4713, // NTT / OCN
  2516, // KDDI
  17676, // SoftBank
  2518, // BIGLOBE
  17511, // K-Opticom / eo Hikari
  7473, // Singtel
  4657, // StarHub
  2856, // BT
  5089, // Virgin Media
  3320, // Deutsche Telekom
  3215, // Orange
  1221, // Telstra
  812, // Rogers
  577, // Bell Canada
  852, // TELUS
  3462, // Chunghwa Telecom
  4766, // KT
  9318, // SK Broadband
  4134, // ChinaNet
  4837, // China169
  9808, // China Mobile
  133357, // Frontier
]);

const VPN_KEYWORDS = /\b(nordvpn|mullvad|expressvpn|surfshark|protonvpn|cyberghost|private internet access|pia vpn|windscribe|warp|cloudflare warp|tailscale|hide\.me|ipvanish)\b/i;

const TRANSIT_KEYWORDS = /\b(gtt communications|cogent|hurricane electric|arelion|level ?3)\b/i;

const DATACENTER_KEYWORDS = /\b(aws|amazon|google cloud|google llc|azure|microsoft|digitalocean|vultr|choopa|linode|akamai|hetzner|ovh|oracle|alicloud|alibaba|tencent|huawei|m247|datacamp|cdn77|bandwagon|it7|dmit|leaseweb|contabo|scaleway|racknerd|colocrossing|buyvm|frantech|peg tech|zenlayer|psychz|sharktech|multacom|hosthatch|misaka|xtom|g-core|gcore|aeza|hostinger|kamatera|upcloud|ionos|interserver|serverius|i3d|clawcloud|greencloud|spartanhost|gthost|datapacket|v\.ps|hosting|cloud|datacenter|data center|vps|colocation|colo|dedicated server|server hosting|cloudways)\b/i;

const RESIDENTIAL_KEYWORDS = /\b(residential|broadband|fiber|fibre|cable|telecom|telecommunications|wireless|mobile|comcast|xfinity|at&t|verizon|spectrum|charter|cox|ntt|kddi|softbank|singtel|starhub|british telecom|virgin media|deutsche telekom|telstra|rogers|bell canada|telus|chunghwa|chinanet|china unicom|china mobile)\b/i;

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

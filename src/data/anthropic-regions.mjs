/**
 * Auditable ISO-3166-1 alpha-2 region tables for Anthropic availability.
 * Reference: Anthropic's publicly listed supported countries and restricted regions.
 */

export const UNSUPPORTED_REGIONS = new Set([
  'CN', // China Mainland
  'HK', // Hong Kong
  'MO', // Macau
  'RU', // Russia
  'BY', // Belarus
  'KP', // North Korea
  'IR', // Iran
  'SY', // Syria
  'CU', // Cuba
  'VE', // Venezuela
  'AF', // Afghanistan
  'SD', // Sudan
  'SS', // South Sudan
  'MM', // Myanmar
  'LY', // Libya
  'YE', // Yemen
  'SO', // Somalia
  'CF', // Central African Republic
  'CD', // Democratic Republic of the Congo
  'ER', // Eritrea
  'IQ', // Iraq
  'LB', // Lebanon
  'NI', // Nicaragua
  'ZW', // Zimbabwe
]);

export const SUPPORTED_REGIONS = new Set([
  'US', 'CA', 'GB', 'JP', 'SG', 'KR', 'TW', 'AU', 'NZ',
  'DE', 'FR', 'NL', 'SE', 'CH', 'IE', 'ES', 'IT', 'PL',
  'FI', 'NO', 'DK', 'BE', 'AT', 'PT', 'CZ', 'GR', 'HU',
  'RO', 'BG', 'HR', 'SK', 'SI', 'EE', 'LV', 'LT', 'LU',
  'MT', 'CY', 'IS', 'IL', 'IN', 'ID', 'MY', 'PH', 'TH',
  'VN', 'BD', 'LK', 'NP', 'PK', 'BR', 'MX', 'AR', 'CL',
  'CO', 'PE', 'CR', 'PA', 'UY', 'EC', 'DO', 'GT', 'ZA',
  'NG', 'KE', 'EG', 'MA', 'GH', 'AE', 'SA', 'QA', 'KW',
  'OM', 'BH', 'JO', 'TR', 'UA',
]);

/**
 * Classify an ISO-2 country code for Anthropic service eligibility.
 * @param {string | null | undefined} countryCode
 * @returns {'supported' | 'unsupported' | 'unknown'}
 */
export function classifyRegion(countryCode) {
  if (!countryCode || typeof countryCode !== 'string') return 'unknown';
  const code = countryCode.trim().toUpperCase();
  if (!code || code === 'XX' || code === 'T1') return 'unknown';
  if (UNSUPPORTED_REGIONS.has(code)) return 'unsupported';
  if (SUPPORTED_REGIONS.has(code)) return 'supported';
  return 'unknown';
}

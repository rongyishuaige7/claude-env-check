/**
 * Auditable ISO-3166-1 alpha-2 region tables for Anthropic availability.
 * Loaded from canonical src/data/rules.json (cross-checked against check.sh & check.ps1).
 */
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const rules = require('./rules.json');

export const UNSUPPORTED_REGIONS = new Set(rules.regions.unsupported);
export const SUPPORTED_REGIONS = new Set(rules.regions.supported);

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

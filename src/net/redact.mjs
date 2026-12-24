/**
 * Redacts embedded credentials from proxy URLs and optionally masks IP addresses.
 * Pure, read-only privacy helpers.
 */

/**
 * Strip username/password from any proxy URL string.
 * @param {string | null | undefined} raw
 * @returns {string | null}
 */
export function redactProxyUrl(raw) {
  if (!raw || typeof raw !== 'string') return null;
  const trimmed = raw.trim();
  if (!trimmed) return null;

  const explicit = /^[a-z][a-z0-9+.-]*:\/\//i.test(trimmed);
  try {
    const parsed = new URL(explicit ? trimmed : 'http://' + trimmed);
    if (!parsed.host) return '[invalid-url]';
    const scheme = explicit ? parsed.protocol + '//' : '';
    return scheme + (parsed.username || parsed.password ? '***@' : '') + parsed.host;
  } catch {
    return '[invalid-url]';
  }
}

/**
 * Mask an IPv4 or IPv6 address for screenshot safety when --mask-ip is enabled.
 * @param {string | null | undefined} ip
 * @returns {string | null}
 */
export function maskIp(ip) {
  if (!ip || typeof ip !== 'string') return null;
  const trimmed = ip.trim();
  if (!trimmed) return null;

  if (trimmed.includes(':')) {
    const parts = trimmed.split(':').filter((p, idx) => p.length > 0 || idx === 0);
    if (parts.length >= 2) {
      return `${parts[0]}:${parts[1]}:*:*`;
    }
    return '*:*:*';
  }

  const octets = trimmed.split('.');
  if (octets.length === 4) {
    return `${octets[0]}.${octets[1]}.*.*`;
  }
  return trimmed;
}

/**
 * Extract only safe hostname (no query string, path, or credentials) from a custom base URL.
 * @param {string | null | undefined} raw
 * @returns {string | null}
 */
export function redactBaseUrl(raw) {
  if (!raw || typeof raw !== 'string') return null;
  const trimmed = raw.trim();
  if (!trimmed) return null;
  try {
    const u = new URL(trimmed);
    return `${u.protocol}//${u.host}`;
  } catch {
    return '[invalid-url]';
  }
}

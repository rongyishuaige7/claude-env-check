import { readFileSync, writeFileSync } from 'node:fs';
import { getMessages } from '../src/i18n/index.mjs';

const root = new URL('../', import.meta.url);
const read = file => readFileSync(new URL(file, root), 'utf8').replace(/\r\n/g, '\n');
const rules = JSON.parse(read('src/data/rules.json'));
const { asns, keywords, regions, domesticCnDns, findings, thresholds, caps, residueThresholds } = rules;
const en = getMessages('en');
const zh = getMessages('zh');
const quote = value => "'" + value.replaceAll("'", "'\\''") + "'";
const psQuote = value => "'" + value.replaceAll("'", "''").replace(/[^\x00-\x7f]/g,
  ch => '\\u' + ch.charCodeAt(0).toString(16).padStart(4, '0')) + "'";

function replace(text, regex, build, count = 1) {
  let matches = 0;
  const result = text.replace(regex, (...args) => {
    matches++;
    return build(...args);
  });
  if (matches !== count) throw new Error('Unexpected match count for ' + regex + ' (' + matches + ')');
  return result;
}

function generateFindings(text, ps) {
  // The standalone scripts keep platform-specific detail and remediation text.
  const ids = new Set([...text.matchAll(ps ? /Add-Finding '(\w+)'/g : /add_finding "(\w+)"/g)].map(m => m[1]));
  const lines = [ps ? '  $findingRules = @{' : '  case "$id" in'];
  for (const [id, { severity, points, critical }] of Object.entries(findings)) {
    if (!ids.delete(id)) throw new Error('No check for ' + id);
    const english = en.findings[id].title;
    const chinese = zh.findings[id].title;
    if (ps) {
      lines.push("    " + id + " = @('" + severity + "', " + points + ', $' + Boolean(critical) +
        ', ' + psQuote(english) + ', ' + psQuote(chinese) + ')');
    } else {
      lines.push('    ' + id + ') sev=' + severity + '; pts=' + points + (critical ? '; CRITICAL=1' : '') +
        '; [ "$LANG_MODE" = en ] && title=' + quote(english) + ' || title=' + quote(chinese) + ' ;;');
    }
  }
  if (ids.size) throw new Error('Unknown checks: ' + [...ids]);
  lines.push(ps ? '  }' : '  esac');
  return replace(text, /(  # BEGIN GENERATED findings\n)[\s\S]*?(\n?  # END GENERATED findings)/,
    (_, start, end) => start + lines.join('\n') + '\n' + '  ' + end.trim());
}

function generateCoverage(text, ps) {
  const labels = Object.entries(en.coverage);
  const lines = [ps ? '  $coverageLabels = @{' : '  case "$1" in'];
  for (const [key, english] of labels) {
    const chinese = zh.coverage[key];
    if (!chinese) throw new Error('Missing coverage label ' + key);
    lines.push(ps
      ? '    ' + key + ' = @(' + psQuote(english) + ', ' + psQuote(chinese) + ')'
      : '    ' + key + ') [ "$LANG_MODE" = en ] && printf %s ' + quote(english) +
        ' || printf %s ' + quote(chinese) + ' ;;');
  }
  lines.push(ps ? '  }' : '    *) printf %s "$1" ;;\n  esac');
  return replace(text, /(  # BEGIN GENERATED coverage\n)[\s\S]*?(  # END GENERATED coverage)/,
    (_, start, end) => start + lines.join('\n') + '\n' + end);
}

function generateBash(text) {
  for (const [key, values] of Object.entries({ ...regions, domestic: domesticCnDns })) {
    text = replace(text, new RegExp("    [A-Z0-9.|]+\\)\\n      printf '" + key + "'"),
      () => '    ' + values.join('|') + ")\n      printf '" + key + "'");
  }
  for (const key of Object.keys(keywords)) {
    const suffix = key === 'vpn' ? ' ' : '\n      ';
    text = replace(text, new RegExp("    [0-9|]+\\)\\s*printf '" + key + "'; return", 'g'),
      () => '    ' + asns[key].join('|') + ')' + suffix + "printf '" + key + "'; return", 2);
    text = replace(text, new RegExp("grep -Eq '[^\\n]+'; then\\n    printf '" + key + "'"),
      () => "grep -Eq '(^|[^a-z0-9_])(" + keywords[key] + ")([^a-z0-9_]|$)'; then\n    printf '" + key + "'");
  }
  text = replace(text, /    [0-9|]+\) return 0 ;;/, () => '    ' + asns.relayVps.join('|') + ') return 0 ;;');
  text = replace(text, /[0-9|]+\) ACTIVE_ASN_SUBTYPE=/, () => asns.cellular.join('|') + ') ACTIVE_ASN_SUBTYPE=');
  text = replace(text, /CAP_RELAY_VPS=\d+/, () => 'CAP_RELAY_VPS=' + caps.relayVps);
  text = replace(text, /CAP_VPN=\d+/, () => 'CAP_VPN=' + caps.vpn);
  text = replace(text, /CAP_UNVERIFIED=\d+/, () => 'CAP_UNVERIFIED=' + caps.unverified);
  text = replace(text, /RESIDUE_HEAVY_HITS=\d+/, () => 'RESIDUE_HEAVY_HITS=' + residueThresholds.heavyHits);
  text = replace(text, /RESIDUE_HEAVY_TAGS=\d+/, () => 'RESIDUE_HEAVY_TAGS=' + residueThresholds.heavyTags);
  text = replace(text, /(\[ "\$CRITICAL" -eq 1 \] \|\| \[ "\$SCORE" -lt )\d+/, (_, prefix) => prefix + thresholds.medium);
  text = replace(text, /(elif \[ "\$SCORE" -lt )\d+/, (_, prefix) => prefix + thresholds.low);
  return generateCoverage(generateFindings(text, false), false);
}

function generatePowerShell(text) {
  const tables = {
    SupportedRegions: regions.supported, UnsupportedRegions: regions.unsupported,
    DomesticDnsIps: domesticCnDns, VpnAsns: asns.vpn, ResAsns: asns.residential,
    DcAsns: asns.datacenter, TransitAsns: asns.transit, CellularAsns: asns.cellular,
    RelayVpsAsns: asns.relayVps,
  };
  for (const [key, values] of Object.entries(tables)) {
    const data = values.map(v => typeof v === 'string' ? psQuote(v) : v).join(',');
    text = replace(text, new RegExp('  \\$' + key + ' += @\\([^)]+\\)'), () => '  $' + key + ' = @(' + data + ')');
  }
  for (const [key, pattern] of Object.entries(keywords)) {
    text = replace(text, new RegExp("\\$label -match '[^\\n]+'\\) \\{ return '" + key + "'"),
      () => "$label -match '\\b(" + pattern + ")\\b') { return '" + key + "'");
  }
  text = replace(text, /\$CapRelayVps = \d+/, () => '$CapRelayVps = ' + caps.relayVps);
  text = replace(text, /\$CapVpn = \d+/, () => '$CapVpn = ' + caps.vpn);
  text = replace(text, /\$CapUnverified = \d+/, () => '$CapUnverified = ' + caps.unverified);
  text = replace(text, /\$ResidueHeavyHits = \d+/, () => '$ResidueHeavyHits = ' + residueThresholds.heavyHits);
  text = replace(text, /\$ResidueHeavyTags = \d+/, () => '$ResidueHeavyTags = ' + residueThresholds.heavyTags);
  text = replace(text, /(\$script:critical -or \$finalScore -lt )\d+/, (_, prefix) => prefix + thresholds.medium);
  text = replace(text, /(elseif \(\$finalScore -lt )\d+/, (_, prefix) => prefix + thresholds.low);
  return generateCoverage(generateFindings(text, true), true);
}

for (const [file, generate] of [['check.sh', generateBash], ['check.ps1', generatePowerShell]]) {
  const actual = read(file);
  const expected = generate(actual);
  if (actual === expected) continue;
  if (process.argv.includes('--check')) {
    console.error(file + ' differs from shared rules. Run npm run generate.');
    process.exitCode = 1;
  } else {
    writeFileSync(new URL(file, root), expected);
  }
}

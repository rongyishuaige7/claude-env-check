/**
 * Terminal display-width calculation & Unicode-safe wrapping/padding.
 * Handles ANSI escape sequences and East Asian Wide / Fullwidth characters (2 columns).
 */

const ANSI_RE = /\x1b\[[0-9;]*m/g;

export function stripAnsi(str) {
  return String(str ?? '').replace(ANSI_RE, '');
}

function isWideCodePoint(cp) {
  return (
    (cp >= 0x1100 && cp <= 0x115f) || // Hangul Jamo
    cp === 0x2329 ||
    cp === 0x232a ||
    (cp >= 0x2e80 && cp <= 0x303e) || // CJK Radicals / Punctuation
    (cp >= 0x3040 && cp <= 0x33ff) || // Hiragana, Katakana, Bopomofo, CJK Compatibility
    (cp >= 0x3400 && cp <= 0x4dbf) || // CJK Extension A
    (cp >= 0x4e00 && cp <= 0x9fff) || // CJK Unified Ideographs
    (cp >= 0xa000 && cp <= 0xa4cf) || // Yi
    (cp >= 0xac00 && cp <= 0xd7a3) || // Hangul Syllables
    (cp >= 0xf900 && cp <= 0xfaff) || // CJK Compatibility Ideographs
    (cp >= 0xfe10 && cp <= 0xfe19) ||
    (cp >= 0xfe30 && cp <= 0xfe6f) || // CJK Compatibility Forms
    (cp >= 0xff01 && cp <= 0xff60) || // Fullwidth ASCII / Punctuation
    (cp >= 0xffe0 && cp <= 0xffe6) ||
    (cp >= 0x20000 && cp <= 0x2fffd) ||
    (cp >= 0x30000 && cp <= 0x3fffd)
  );
}

function isZeroWidthCodePoint(cp) {
  return (
    (cp >= 0x0300 && cp <= 0x036f) ||
    (cp >= 0x200b && cp <= 0x200d) ||
    cp === 0xfe0e ||
    cp === 0xfe0f
  );
}

export function charWidth(ch) {
  const cp = ch.codePointAt(0);
  if (cp === undefined || isZeroWidthCodePoint(cp)) return 0;
  if (isWideCodePoint(cp)) return 2;
  return 1;
}

export function displayWidth(str) {
  const clean = stripAnsi(str);
  let width = 0;
  for (const ch of clean) {
    width += charWidth(ch);
  }
  return width;
}

export function padRight(str, targetWidth) {
  const w = displayWidth(str);
  if (w >= targetWidth) return str;
  return str + ' '.repeat(targetWidth - w);
}

export function padLeft(str, targetWidth) {
  const w = displayWidth(str);
  if (w >= targetWidth) return str;
  return ' '.repeat(targetWidth - w) + str;
}

export function truncateToWidth(str, maxWidth) {
  const raw = String(str ?? '');
  if (displayWidth(raw) <= maxWidth) return raw;
  if (maxWidth <= 1) return stripAnsi(raw).slice(0, maxWidth);

  let acc = '';
  let width = 0;
  let hasAnsi = false;
  let i = 0;

  while (i < raw.length) {
    if (raw[i] === '\x1b' && raw[i + 1] === '[') {
      const m = raw.slice(i).match(/^\x1b\[[0-9;]*m/);
      if (m) {
        acc += m[0];
        hasAnsi = true;
        i += m[0].length;
        continue;
      }
    }
    const cp = raw.codePointAt(i);
    const ch = String.fromCodePoint(cp);
    const cw = charWidth(ch);
    if (width + cw > maxWidth - 1) {
      return hasAnsi ? `${acc}…\x1b[0m` : `${acc}…`;
    }
    acc += ch;
    width += cw;
    i += ch.length;
  }
  return acc;
}

const NO_LINE_START_PUNCT = new Set([
  '。', '，', '、', '；', '：', '！', '？', '）', '》', '】', '」', '』', '”', '’',
  '.', ',', ';', ':', '!', '?', ')',
]);

export function wrapText(str, maxWidth) {
  const clean = String(str ?? '').trim();
  if (!clean) return [''];
  if (maxWidth <= 4) return [clean];

  const lines = [];
  let current = '';
  let currentW = 0;

  for (const ch of clean) {
    if (ch === '\n') {
      lines.push(current);
      current = '';
      currentW = 0;
      continue;
    }
    const cw = charWidth(ch);
    if (currentW + cw > maxWidth) {
      // Preserve short ASCII words, CLI flags (--cleanup-check), & IPv4 literals (8.8.8.8) intact across wrap boundaries
      const isAsciiAlnum = (c) => /^[A-Za-z0-9]$/.test(c);
      const isWordTok = (c) => /^[A-Za-z0-9._-]$/.test(c);
      const prevChar = current.length > 0 ? current[current.length - 1] : '';
      const midWordOrIp =
        (isAsciiAlnum(ch) && isWordTok(prevChar)) ||
        ((ch === '.' || ch === '-' || ch === '_') && isWordTok(prevChar));
      let wordHandled = false;
      if (midWordOrIp) {
        let idx = current.length - 1;
        while (idx > 0 && isWordTok(current[idx - 1])) idx -= 1;
        const tokLen = current.length - idx;
        if (idx > 0 && tokLen <= Math.floor(maxWidth * 0.45)) {
          const head = current.slice(0, idx).replace(/\s+$/, '');
          if (head) {
            lines.push(head);
            current = current.slice(idx) + ch;
            currentW = displayWidth(current);
            wordHandled = true;
          }
        }
      }
      if (wordHandled) continue;

      // Break nicely at last ASCII space only if very close to line end (avoids huge gaps on mixed CJK+URL lines)
      const lastSpace = current.lastIndexOf(' ');
      if (lastSpace > Math.floor(current.length * 0.72) && ch !== ' ' && !NO_LINE_START_PUNCT.has(ch)) {
        lines.push(current.slice(0, lastSpace));
        const remainder = current.slice(lastSpace + 1) + ch;
        current = remainder;
        currentW = displayWidth(remainder);
      } else if (NO_LINE_START_PUNCT.has(ch) && current.length >= 2) {
        // Keep consecutive closing/trailing punctuation attached to preceding non-punct char (避头尾)
        const chars = Array.from(current);
        const moved = [];
        while (chars.length > 1 && moved.length < 4 && NO_LINE_START_PUNCT.has(chars[chars.length - 1])) {
          moved.push(chars.pop());
        }
        if (chars.length > 1 && moved.length < 4 && chars[chars.length - 1] !== ' ') {
          const pulled = chars.pop();
          moved.push(pulled);
          // If the pulled char ends a short ASCII word (e.g. "IP。"), pull the full word intact
          if (isWordTok(pulled)) {
            while (
              chars.length > 1 &&
              moved.length < Math.floor(maxWidth * 0.45) &&
              isWordTok(chars[chars.length - 1])
            ) {
              moved.push(chars.pop());
            }
          }
        }
        const head = chars.join('').replace(/\s+$/, '');
        if (head) {
          lines.push(head);
          current = moved.reverse().join('') + ch;
          currentW = displayWidth(current);
        } else {
          lines.push(current);
          current = ch;
          currentW = cw;
        }
      } else {
        lines.push(current);
        if (ch === ' ') {
          current = '';
          currentW = 0;
        } else {
          current = ch;
          currentW = cw;
        }
      }
    } else {
      current += ch;
      currentW += cw;
    }
  }

  if (current || lines.length === 0) {
    lines.push(current);
  }
  return lines;
}

/**
 * Minimal ANSI SGR color helpers honoring --no-color and NO_COLOR.
 */

export function createStyler(useColor) {
  const wrap = (open, close = '\x1b[0m') =>
    useColor ? (str) => `${open}${str}${close}` : (str) => String(str);

  return {
    bold: wrap('\x1b[1m', '\x1b[22m\x1b[0m'),
    dim: wrap('\x1b[2m', '\x1b[22m\x1b[0m'),
    red: wrap('\x1b[31m'),
    green: wrap('\x1b[32m'),
    yellow: wrap('\x1b[33m'),
    blue: wrap('\x1b[34m'),
    cyan: wrap('\x1b[36m'),
    gray: wrap('\x1b[90m'),
    white: wrap('\x1b[97m'),
  };
}

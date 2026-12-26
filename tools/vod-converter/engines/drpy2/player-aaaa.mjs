// Pure-data MacCMS `player_aaaa` extractor & direct stream (.m3u8/.mp4) validator.
// Strictly uses balanced brace scanning + JSON.parse — ZERO eval, ZERO Function, ZERO script execution.

const PLAYER_VAR_RE = /\b(?:var\s+|window\.)?(?:player_aaaa|player_data)\s*=/g;

// Pure-JS safe unescape supporting both %uXXXX (legacy JS escape()) and UTF-8 %XX sequences.
export function safeUnescape(input) {
  if (typeof input !== 'string') return '';
  let out = '';
  let i = 0;
  const len = input.length;
  while (i < len) {
    if (input[i] === '%') {
      if (input[i + 1] === 'u' && /^[0-9a-fA-F]{4}$/.test(input.slice(i + 2, i + 6))) {
        out += String.fromCharCode(parseInt(input.slice(i + 2, i + 6), 16));
        i += 6;
        continue;
      }
      // Collect contiguous %XX bytes so multi-byte UTF-8 sequences decode accurately.
      if (/^[0-9a-fA-F]{2}$/.test(input.slice(i + 1, i + 3))) {
        let end = i;
        while (end < len && input[end] === '%' && /^[0-9a-fA-F]{2}$/.test(input.slice(end + 1, end + 3))) {
          end += 3;
        }
        const slice = input.slice(i, end);
        try {
          out += decodeURIComponent(slice);
        } catch {
          // Fallback byte-by-byte for legacy Latin-1 escape() output
          for (let j = i; j < end; j += 3) {
            out += String.fromCharCode(parseInt(input.slice(j + 1, j + 3), 16));
          }
        }
        i = end;
        continue;
      }
    }
    out += input[i];
    i++;
  }
  return out;
}

export function normalizeBase64(raw) {
  if (typeof raw !== 'string') throw new Error('Invalid base64 payload');
  let cleaned = raw.replace(/\s+/g, '').replace(/-/g, '+').replace(/_/g, '/');
  if (!cleaned || /[^A-Za-z0-9+/=]/.test(cleaned)) {
    throw new Error('Invalid base64 characters');
  }
  const rem = cleaned.length % 4;
  if (rem === 1) throw new Error('Invalid base64 length');
  if (rem === 2) cleaned += '==';
  else if (rem === 3) cleaned += '=';
  return cleaned;
}

// Extract balanced JSON object literal `{...}` starting at `startIndex`, skipping strings cleanly.
function sliceBalancedJsonObject(text, startIndex) {
  let i = startIndex;
  const len = text.length;
  while (i < len && /\s/.test(text[i])) i++;
  if (text[i] !== '{') return null;

  const begin = i;
  let depth = 0;
  let inString = false;
  let escaped = false;

  while (i < len) {
    const ch = text[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch === '\\') {
        escaped = true;
      } else if (ch === '"') {
        inString = false;
      }
    } else {
      if (ch === '"') {
        inString = true;
      } else if (ch === '{') {
        depth++;
      } else if (ch === '}') {
        depth--;
        if (depth === 0) {
          return text.slice(begin, i + 1);
        }
      }
    }
    i++;
  }
  return null;
}

export function extractPlayerAaaaJson(html) {
  if (typeof html !== 'string' || !html) return null;
  PLAYER_VAR_RE.lastIndex = 0;
  let match;
  while ((match = PLAYER_VAR_RE.exec(html)) !== null) {
    const jsonSlice = sliceBalancedJsonObject(html, match.index + match[0].length);
    if (!jsonSlice) continue;
    try {
      const parsed = JSON.parse(jsonSlice);
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
        return parsed;
      }
    } catch {
      // Malformed JSON or injected JS expression — reject strictly without executing.
      continue;
    }
  }
  return null;
}

function isPrivateOrBlockedHost(rawHost) {
  if (!rawHost || typeof rawHost !== 'string') return true;
  const host = rawHost.toLowerCase();
  if (host.includes('%')) return true;
  if (
    host === 'localhost' ||
    host.endsWith('.localhost') ||
    host.endsWith('.local') ||
    host.endsWith('.internal')
  ) {
    return true;
  }

  // Bracketed IPv6 literal
  if (host.startsWith('[') && host.endsWith(']')) {
    const ip6 = host.slice(1, -1);
    if (
      ip6 === '::1' ||
      ip6 === '::' ||
      ip6 === '0:0:0:0:0:0:0:1' ||
      ip6 === '0:0:0:0:0:0:0:0' ||
      /^f[cd][0-9a-f]{2}:/i.test(ip6) ||
      /^fe[89ab][0-9a-f]:/i.test(ip6) ||
      ip6.startsWith('::ffff:')
    ) {
      return true;
    }
    return false;
  }

  // Obfuscated single-integer / hex / octal IPv4 hostnames
  if (/^(?:0x[0-9a-f]+|0[0-7]+|\d+)$/i.test(host)) return true;

  // Dotted IPv4 literal
  const ipv4Match = host.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
  if (ipv4Match) {
    const octets = ipv4Match.slice(1).map(n => Number(n));
    if (octets.some(n => n > 255)) return true;
    const [a, b] = octets;
    if (
      a === 0 ||
      a === 10 ||
      a === 127 ||
      (a === 100 && b >= 64 && b <= 127) ||
      (a === 169 && b === 254) ||
      (a === 172 && b >= 16 && b <= 31) ||
      (a === 192 && b === 168) ||
      a >= 224
    ) {
      return true;
    }
  }
  return false;
}

export function validateDirectStreamUrl(rawUrl) {
  if (typeof rawUrl !== 'string') throw new Error('Invalid stream URL');
  const trimmed = rawUrl.trim();
  if (!trimmed || /[\x00-\x1f\x7f\s\\#]/.test(trimmed)) {
    throw new Error('Invalid stream URL');
  }
  const authorityMatch = trimmed.match(/^(https?):\/\/([^/?#]+)(\/[^?#]*)?(?:\?[^#]*)?$/i);
  if (!authorityMatch) {
    throw new Error('Non-HTTP stream URL');
  }
  const authority = authorityMatch[2];
  if (authority.includes('@')) {
    throw new Error('Credentials in stream URL are forbidden');
  }
  // Extract host without port (preserving bracketed IPv6)
  const host = authority.startsWith('[')
    ? authority.slice(0, authority.indexOf(']') + 1)
    : authority.split(':')[0];
  if (!host || isPrivateOrBlockedHost(host)) {
    throw new Error('Private or blocked stream host');
  }

  const pathname = authorityMatch[3] || '';
  const extMatch = pathname.match(/\.(m3u8|mp4)$/i);
  if (!extMatch) {
    throw new Error('Stream URL is not a direct m3u8/mp4 media stream');
  }

  return {
    url: trimmed,
    format: extMatch[1].toLowerCase() === 'mp4' ? 'mp4' : 'hls',
  };
}

export async function decodePlayerAaaaUrl(payload, base64Decode) {
  if (!payload || typeof payload !== 'object' || typeof payload.url !== 'string' || !payload.url.trim()) {
    throw new Error('Missing player_aaaa url');
  }
  const encrypt = payload.encrypt === undefined || payload.encrypt === null
    ? '0'
    : String(payload.encrypt).trim();

  let decoded;
  if (encrypt === '0' || encrypt === '') {
    decoded = payload.url.trim();
  } else if (encrypt === '1') {
    decoded = safeUnescape(payload.url.trim());
  } else if (encrypt === '2') {
    const normalized = normalizeBase64(payload.url.trim());
    const b64Text = await base64Decode(normalized);
    decoded = safeUnescape(b64Text);
  } else {
    throw new Error('Unsupported player_aaaa encrypt mode');
  }

  return validateDirectStreamUrl(decoded);
}

function defaultNodeBase64Decode(b64) {
  return Buffer.from(b64, 'base64').toString('utf8');
}

export async function extractDirectStreamFromPlayPage(html, { base64Decode = defaultNodeBase64Decode } = {}) {
  const payload = extractPlayerAaaaJson(html);
  if (!payload) {
    throw new Error('No valid player_aaaa payload found');
  }
  return decodePlayerAaaaUrl(payload, base64Decode);
}

// Self-contained pure-JS runtime helper bundle serialized into QuickJS plugins (zero eval / Function).
export function createPlayerAaaaRuntime(base64Decode) {
  function safeUnescape(input) {
    if (typeof input !== 'string') return '';
    let out = '';
    let i = 0;
    const len = input.length;
    while (i < len) {
      if (input[i] === '%') {
        if (input[i + 1] === 'u' && /^[0-9a-fA-F]{4}$/.test(input.slice(i + 2, i + 6))) {
          out += String.fromCharCode(parseInt(input.slice(i + 2, i + 6), 16));
          i += 6;
          continue;
        }
        if (/^[0-9a-fA-F]{2}$/.test(input.slice(i + 1, i + 3))) {
          let end = i;
          while (end < len && input[end] === '%' && /^[0-9a-fA-F]{2}$/.test(input.slice(end + 1, end + 3))) {
            end += 3;
          }
          const slice = input.slice(i, end);
          try {
            out += decodeURIComponent(slice);
          } catch {
            for (let j = i; j < end; j += 3) {
              out += String.fromCharCode(parseInt(input.slice(j + 1, j + 3), 16));
            }
          }
          i = end;
          continue;
        }
      }
      out += input[i];
      i++;
    }
    return out;
  }

  function normalizeBase64(raw) {
    if (typeof raw !== 'string') throw Error('Invalid base64 payload');
    let cleaned = raw.replace(/\s+/g, '').replace(/-/g, '+').replace(/_/g, '/');
    if (!cleaned || /[^A-Za-z0-9+/=]/.test(cleaned)) throw Error('Invalid base64 characters');
    const rem = cleaned.length % 4;
    if (rem === 1) throw Error('Invalid base64 length');
    if (rem === 2) cleaned += '==';
    else if (rem === 3) cleaned += '=';
    return cleaned;
  }

  function sliceBalanced(text, startIndex) {
    let i = startIndex;
    const len = text.length;
    while (i < len && /\s/.test(text[i])) i++;
    if (text[i] !== '{') return null;
    const begin = i;
    let depth = 0;
    let inString = false;
    let escaped = false;
    while (i < len) {
      const ch = text[i];
      if (inString) {
        if (escaped) escaped = false;
        else if (ch === '\\') escaped = true;
        else if (ch === '"') inString = false;
      } else {
        if (ch === '"') inString = true;
        else if (ch === '{') depth++;
        else if (ch === '}') {
          depth--;
          if (depth === 0) return text.slice(begin, i + 1);
        }
      }
      i++;
    }
    return null;
  }

  function isBlockedHost(rawHost) {
    if (!rawHost) return true;
    const host = rawHost.toLowerCase();
    if (host.includes('%')) return true;
    if (host === 'localhost' || host.endsWith('.localhost') || host.endsWith('.local') || host.endsWith('.internal')) return true;
    if (host.startsWith('[') && host.endsWith(']')) {
      const ip6 = host.slice(1, -1);
      if (ip6 === '::1' || ip6 === '::' || ip6 === '0:0:0:0:0:0:0:1' || ip6 === '0:0:0:0:0:0:0:0' ||
          /^f[cd][0-9a-f]{2}:/i.test(ip6) || /^fe[89ab][0-9a-f]:/i.test(ip6) || ip6.startsWith('::ffff:')) return true;
      return false;
    }
    if (/^(?:0x[0-9a-f]+|0[0-7]+|\d+)$/i.test(host)) return true;
    const m = host.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
    if (m) {
      const a = Number(m[1]), b = Number(m[2]), c = Number(m[3]), d = Number(m[4]);
      if (a > 255 || b > 255 || c > 255 || d > 255) return true;
      if (a === 0 || a === 10 || a === 127 || (a === 100 && b >= 64 && b <= 127) ||
          (a === 169 && b === 254) || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168) || a >= 224) return true;
    }
    return false;
  }

  function validateDirectStream(rawUrl) {
    if (typeof rawUrl !== 'string') throw Error('Invalid stream URL');
    const trimmed = rawUrl.trim();
    if (!trimmed || /[\x00-\x1f\x7f\s\\#]/.test(trimmed)) throw Error('Invalid stream URL');
    const m = trimmed.match(/^(https?):\/\/([^/?#]+)(\/[^?#]*)?(?:\?[^#]*)?$/i);
    if (!m) throw Error('Non-HTTP stream URL');
    const authority = m[2];
    if (authority.includes('@')) throw Error('Forbidden stream URL credentials');
    const host = authority.startsWith('[') ? authority.slice(0, authority.indexOf(']') + 1) : authority.split(':')[0];
    if (!host || isBlockedHost(host)) throw Error('Blocked stream host');
    const ext = (m[3] || '').match(/\.(m3u8|mp4)$/i);
    if (!ext) throw Error('Non-direct stream URL');
    return { url: trimmed, format: ext[1].toLowerCase() === 'mp4' ? 'mp4' : 'hls' };
  }

  async function extractFromHtml(html) {
    if (typeof html !== 'string' || !html) throw Error('Empty play page');
    const re = /\b(?:var\s+|window\.)?(?:player_aaaa|player_data)\s*=/g;
    let match;
    while ((match = re.exec(html)) !== null) {
      const slice = sliceBalanced(html, match.index + match[0].length);
      if (!slice) continue;
      let payload;
      try { payload = JSON.parse(slice); } catch { continue; }
      if (!payload || typeof payload !== 'object' || Array.isArray(payload) || typeof payload.url !== 'string') continue;
      const enc = payload.encrypt === undefined || payload.encrypt === null ? '0' : String(payload.encrypt).trim();
      let decoded;
      if (enc === '0' || enc === '') decoded = payload.url.trim();
      else if (enc === '1') decoded = safeUnescape(payload.url.trim());
      else if (enc === '2') decoded = safeUnescape(await base64Decode(normalizeBase64(payload.url.trim())));
      else throw Error('Unsupported player_aaaa encrypt mode');
      return validateDirectStream(decoded);
    }
    throw Error('No valid player_aaaa stream found');
  }

  return { validateDirectStream, extractFromHtml };
}

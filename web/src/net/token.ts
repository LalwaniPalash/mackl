const TOKEN_KEY = 'mackl.token';

let consumedFragment = false;

function readStorage(key: string): string | null {
  try {
    return window.localStorage.getItem(key);
  } catch {
    return null;
  }
}

function writeStorage(key: string, value: string): void {
  try {
    window.localStorage.setItem(key, value);
  } catch {
    // Ignore storage quota or private-mode restrictions.
  }
}

function isValidHexToken(value: string | null): value is string {
  return value !== null && /^[0-9a-f]{64}$/i.test(value);
}

export function initToken(): string | null {
  if (!consumedFragment) {
    consumedFragment = true;
    const hash = window.location.hash;
    if (hash.startsWith('#')) {
      const params = new URLSearchParams(hash.slice(1));
      const candidate = params.get('t');
      if (isValidHexToken(candidate)) {
        // Keep #t= in the URL: iOS "Add to Home Screen" saves the current URL, and the
        // Home Screen app gets its own empty storage. The fragment never reaches the server.
        writeStorage(TOKEN_KEY, candidate);
        return candidate;
      }
    }
  }

  return getToken();
}

function getToken(): string | null {
  const stored = readStorage(TOKEN_KEY);
  return isValidHexToken(stored) ? stored : null;
}

/** Accepts a pasted pairing link or a bare token. Returns false if neither parses. */
export function pairFromText(text: string): boolean {
  const trimmed = text.trim();
  const match = /[#&]t=([0-9a-f]+)/i.exec(trimmed);
  const candidate = match ? match[1] : trimmed;
  if (!isValidHexToken(candidate)) return false;
  writeStorage(TOKEN_KEY, candidate);
  window.history.replaceState(null, '', `${window.location.pathname}#t=${candidate}`);
  return true;
}

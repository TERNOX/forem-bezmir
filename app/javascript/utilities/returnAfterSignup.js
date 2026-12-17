// Fork-only: remembers a page a guest should come back to after signing up.
// The voting app writes it while a guest fills a ballot; onboarding sends the
// new member back there instead of to the home page, and the voting app then
// opens on the summary so the ballot can be sent. The voting app clears it
// once the ballot is sent; otherwise it expires after a day.

export const RETURN_AFTER_SIGNUP_KEY = 'return_after_signup';
// Email confirmation can take a while, so the marker stays valid for a day.
export const RETURN_AFTER_SIGNUP_MAX_AGE = 24 * 60 * 60 * 1000;

/**
 * A same-site path only: one leading slash, no "//host" or "/\host" (browsers
 * read both as another host), no absolute URL. Whitespace and control
 * characters are refused too: browsers drop tabs and newlines from URLs, so
 * "/\t/host" would become "//host".
 */
export function isSameSitePath(path) {
  return (
    typeof path === 'string' &&
    path.startsWith('/') &&
    !path.startsWith('//') &&
    !path.startsWith('/\\') &&
    // eslint-disable-next-line no-control-regex
    !/[\s\u0000-\u001f\u007f]/.test(path)
  );
}

/**
 * Stores the path to come back to and what it belongs to (e.g. "voting:goty").
 * Never throws: the marker is a convenience only.
 */
export function rememberReturnAfterSignup(path, source) {
  if (!isSameSitePath(path)) return;
  try {
    window.localStorage.setItem(
      RETURN_AFTER_SIGNUP_KEY,
      JSON.stringify({ path, source, time: new Date().toISOString() }),
    );
  } catch (_) {
    // Private mode / storage full / no storage.
  }
}

/**
 * @returns {{ path: string, source: string|null, time: string }|null} the
 *   marker if it is valid and fresh, otherwise null.
 */
export function readReturnAfterSignup(now = Date.now()) {
  try {
    const raw = window.localStorage.getItem(RETURN_AFTER_SIGNUP_KEY);
    if (!raw) return null;
    const marker = JSON.parse(raw);
    if (!marker || typeof marker !== 'object') return null;
    if (!isSameSitePath(marker.path)) return null;
    if (typeof marker.time !== 'string') return null;
    const time = Date.parse(marker.time);
    if (Number.isNaN(time) || time > now) return null;
    if (now - time > RETURN_AFTER_SIGNUP_MAX_AGE) return null;
    return {
      path: marker.path,
      source: typeof marker.source === 'string' ? marker.source : null,
      time: marker.time,
    };
  } catch (_) {
    return null;
  }
}

export function clearReturnAfterSignup() {
  try {
    window.localStorage.removeItem(RETURN_AFTER_SIGNUP_KEY);
  } catch (_) {
    // ignore
  }
}

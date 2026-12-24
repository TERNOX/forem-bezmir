import { request } from '@utilities/http';
import { refreshCsrfToken } from '@utilities/refreshCsrfToken';

const TIMEOUT = 20000;
const RETRY_DELAY = 2000;

// Our own refusals are codes ("sold_out"); anything else, such as the sentence
// about a wrong CSRF token, comes from the site around us.
const errorCode = (data) =>
  /^[a-z_]+$/.test(data?.error ?? '') ? data.error : null;

async function attempt(url, options) {
  // A request that never ends would leave the button waiting forever.
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), TIMEOUT);
  try {
    const response = await request(url, {
      ...options,
      signal: controller.signal,
    });
    const data = await response.json().catch(() => null);
    return { status: response.status, ok: response.ok, data };
  } finally {
    clearTimeout(timer);
  }
}

function errorOf({ ok, status, data }) {
  if (ok && data) return null;
  const code = errorCode(data);
  if (code) return code;
  if (status === 422) return 'session';
  return status === 404 ? 'gone' : 'generic';
}

/**
 * Sends a request and never throws. An expired CSRF token is renewed, and
 * "try_again" (the server was busy and saved nothing) is repeated, once each.
 *
 * @returns {Promise<{ data: object|null, error: string|null }>} data may come
 *   together with an error: a refusal carries the member's current state.
 */
export async function send(url, options = {}) {
  try {
    let answer = await attempt(url, options);
    if (errorOf(answer) === 'session') {
      await refreshCsrfToken();
      answer = await attempt(url, options);
    }
    if (errorOf(answer) === 'try_again') {
      await new Promise((resolve) => setTimeout(resolve, RETRY_DELAY));
      answer = await attempt(url, options);
    }
    return { data: answer.data, error: errorOf(answer) };
  } catch (_) {
    return { data: null, error: 'offline' };
  }
}

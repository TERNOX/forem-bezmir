import { request } from '@utilities/http';

/**
 * Requests racing right after sign-in (or a sign-in in another tab) can leave
 * the session without the token in the page's csrf meta tag, and every PUT or
 * POST then gets 422 until a reload. Asks the server for the current token and
 * puts it in the meta tag so later requests on the page work too.
 */
export async function refreshCsrfToken() {
  const response = await request('/async_info/base_data', { method: 'GET' });
  const { token } = await response.json();
  if (!token) throw new Error('No CSRF token in base_data');
  document
    .querySelector("meta[name='csrf-token']")
    ?.setAttribute('content', token);
  return token;
}

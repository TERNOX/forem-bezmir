import { rememberReturnAfterSignup } from '@utilities/returnAfterSignup';

/** Asks to sign in or up; somebody who signs up comes back to this page. */
export function signIn() {
  const { pathname } = window.location;
  rememberReturnAfterSignup(pathname, `giveaway:${pathname}`);
  if (typeof window.showLoginModal === 'function') {
    window.showLoginModal({
      referring_source: 'giveaway',
      trigger: 'giveaway',
    });
  } else {
    window.location.href = '/enter';
  }
}

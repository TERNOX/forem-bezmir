import { Controller } from '@hotwired/stimulus';

/**
 * Fork-only: shows one key in the giveaway key list. The page itself holds only
 * the masked form; every "show" is a request that the server logs.
 */
export default class GiveawayKeyController extends Controller {
  static targets = ['code', 'show', 'copy', 'error'];
  static values = { url: String };

  async show() {
    this.showTarget.disabled = true;
    this.errorTarget.textContent = '';
    try {
      const response = await fetch(this.urlValue, {
        method: 'POST',
        credentials: 'same-origin',
        headers: {
          Accept: 'application/json',
          'X-CSRF-Token': document.querySelector('meta[name="csrf-token"]')
            ?.content,
        },
      });
      const data = await response.json().catch(() => ({}));
      if (!response.ok || !data.code) {
        throw new Error(data.errors?.[0] || 'This key could not be shown.');
      }
      this.codeTarget.textContent = data.code;
      this.showTarget.classList.add('hidden');
      this.copyTarget.classList.remove('hidden');
      this.copyTarget.focus();
    } catch (error) {
      this.errorTarget.textContent = error.message;
      this.showTarget.disabled = false;
    }
  }

  async copy() {
    try {
      await navigator.clipboard.writeText(this.codeTarget.textContent);
      this.copyTarget.textContent = 'Copied';
    } catch {
      window.getSelection().selectAllChildren(this.codeTarget);
    }
  }
}

import { Controller } from '@hotwired/stimulus';

const csrfToken = () =>
  document.querySelector('meta[name="csrf-token"]')?.content;

/**
 * Fork-only: every form of the giveaway admin pages. Sends the form without
 * leaving the page, so that errors keep everything that was typed, and pasted
 * keys never come back from the server in a page.
 *
 * The server answers { location }, { errors: [] } or, for a preview, { html }.
 */
export default class GiveawayFormController extends Controller {
  static targets = ['errors', 'preview', 'previewButton', 'text'];
  static values = { previewUrl: String };

  connect() {
    // "invalid" does not bubble. A wrong field inside a closed "Advanced"
    // would block the form without any visible reason.
    this.openDetails = (event) => {
      const details = event.target.closest('details');
      if (details) details.open = true;
    };
    this.element.addEventListener('invalid', this.openDetails, true);
  }

  disconnect() {
    this.element.removeEventListener('invalid', this.openDetails, true);
  }

  async submit(event) {
    event.preventDefault();
    const data = await this.send(this.element.action);
    if (!data?.location) return;

    // Leave the "sent" page out of the history, and nothing typed behind.
    this.element.reset();
    if (data.location === window.location.pathname) window.location.reload();
    else window.location.replace(data.location);
  }

  async preview() {
    if (!this.element.reportValidity()) return;

    this.clearPreview();
    const data = await this.send(this.previewUrlValue);
    if (!data?.html) return;

    this.previewTarget.innerHTML = data.html;
    this.previewButtonTarget.classList.add('hidden');
  }

  // The preview no longer matches the text.
  clearPreview() {
    if (!this.hasPreviewTarget) return;

    this.previewTarget.innerHTML = '';
    this.previewButtonTarget.classList.remove('hidden');
  }

  async send(url) {
    if (this.sending) return null;

    this.sending = true;
    this.showErrors([]);
    this.toggleButtons(true);
    try {
      const response = await fetch(url, {
        method: 'POST',
        body: new FormData(this.element),
        credentials: 'same-origin',
        headers: { Accept: 'application/json', 'X-CSRF-Token': csrfToken() },
      });
      const data = await response.json().catch(() => ({}));
      if (response.ok) return data;

      this.showErrors(
        data.errors || [
          'This could not be saved. Your text is still here: reload the page in another tab, sign in and try again.',
        ],
      );
    } catch {
      this.showErrors([
        'No connection. Your text is still here, try again in a moment.',
      ]);
    } finally {
      this.sending = false;
      this.toggleButtons(false);
    }
    return null;
  }

  showErrors(errors) {
    const box = this.errorsTarget;
    box.replaceChildren(
      ...errors.map((message) => {
        const line = document.createElement('p');
        line.textContent = message;
        return line;
      }),
    );
    box.classList.toggle('hidden', errors.length === 0);
    if (errors.length > 0) box.focus();
  }

  toggleButtons(disabled) {
    this.element
      .querySelectorAll('button[type=submit], [data-action*="#preview"]')
      .forEach((button) => {
        button.disabled = disabled;
      });
  }
}

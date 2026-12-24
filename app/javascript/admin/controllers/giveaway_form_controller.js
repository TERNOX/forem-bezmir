import { Controller } from '@hotwired/stimulus';

const csrfToken = () =>
  document.querySelector('meta[name="csrf-token"]')?.content;

/**
 * Fork-only: every form of the giveaway admin pages. Sends the form without
 * leaving the page, so that errors keep everything that was typed, and pasted
 * keys never come back from the server in a page.
 *
 * The server answers { location }, { errors: [] } or, for a preview, { html }.
 * Errors may come with { doubtful }: the token to send back once somebody has
 * ticked "these are keys too" (the "ask" targets, where there is no preview).
 */
export default class GiveawayFormController extends Controller {
  static targets = [
    'errors',
    'preview',
    'previewButton',
    'text',
    'ask',
    'askBox',
  ];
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

  // Also when somebody ticks "these are keys too" in the preview: it shows the new
  // result, made by the server.
  async preview({ target }) {
    if (!this.element.reportValidity()) return;

    // With the box, which goes away together with the old preview.
    const form = new FormData(this.element);
    this.clearPreview();
    const { version } = this;
    const data = await this.send(this.previewUrlValue, form);
    // Something was typed meanwhile: this is no longer about the text on the screen.
    if (!data?.html || version !== this.version) return;

    this.previewTarget.innerHTML = data.html;
    this.previewButtonTarget.classList.add('hidden');
    if (target?.id) document.getElementById(target.id)?.focus();
  }

  // The preview, or the question about odd keys, no longer matches the text.
  clearPreview() {
    this.version = (this.version || 0) + 1;
    this.ask(null);
    if (!this.hasPreviewTarget) return;

    this.previewTarget.innerHTML = '';
    this.previewButtonTarget.classList.remove('hidden');
  }

  ask(token) {
    if (!this.hasAskTarget) return;

    this.askTarget.classList.toggle('hidden', !token);
    this.askBoxTarget.checked = false;
    this.askBoxTarget.value = token || '';
  }

  async send(url, body = new FormData(this.element)) {
    if (this.sending) return null;

    this.sending = true;
    this.showErrors([]);
    this.toggleButtons(true);
    try {
      const response = await fetch(url, {
        method: 'POST',
        body,
        credentials: 'same-origin',
        headers: { Accept: 'application/json', 'X-CSRF-Token': csrfToken() },
      });
      const data = await response.json().catch(() => ({}));
      if (response.ok) return data;

      this.ask(data.doubtful);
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

import { Controller } from '@hotwired/stimulus';

const INTERVAL = 5000;
// Longer than any search takes; a forgotten tab must not ask forever.
const MAX_REFRESHES = 240;

/**
 * Fork-only: while the site looks for titles and pictures of prizes, brings the
 * changed rows from a fresh copy of the page. The rest of the page stays as it
 * is, with everything typed into the forms.
 */
export default class GiveawayPrizesController extends Controller {
  static targets = ['part'];
  static values = { pending: Boolean };

  connect() {
    this.refreshes = 0;
    this.schedule();
  }

  disconnect() {
    clearTimeout(this.timer);
    this.disconnected = true;
  }

  schedule() {
    if (!this.pendingValue || this.disconnected) return;
    if (this.refreshes >= MAX_REFRESHES) return;

    this.timer = setTimeout(() => this.refresh(), INTERVAL);
  }

  async refresh() {
    if (!document.hidden) {
      this.refreshes += 1;
      try {
        const response = await fetch(window.location.href, {
          credentials: 'same-origin',
          headers: { Accept: 'text/html' },
        });
        const page = new DOMParser().parseFromString(
          await response.text(),
          'text/html',
        );
        const fresh = response.ok && page.getElementById(this.element.id);
        if (fresh && !this.disconnected) this.update(fresh);
      } catch {
        // No connection: the next try may work.
      }
    }
    this.schedule();
  }

  update(fresh) {
    let postponed = false;
    this.partTargets.forEach((part) => {
      const other = fresh.querySelector(`#${part.id}`);
      if (other && other.dataset.version === part.dataset.version) return;
      // Don't take away the button somebody is about to press.
      if (part.contains(document.activeElement)) postponed = true;
      else if (other) part.replaceWith(document.importNode(other, true));
      else part.remove();
    });
    this.pendingValue =
      postponed || fresh.dataset.giveawayPrizesPendingValue === 'true';
  }
}

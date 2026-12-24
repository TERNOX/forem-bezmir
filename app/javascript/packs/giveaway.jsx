import { h, render } from 'preact';
import { GiveawayApp } from '../giveaways/GiveawayApp';
import { MyGames } from '../giveaways/MyGames';

// Fork-only: the app on /giveaways/:slug and /giveaways/mine.
//
// InstantClick keeps the DOM of the pages a visitor leaves and puts it back
// later, on "back" or on the next click. So the app is taken down with the page
// (its timers stop and a shown key is forgotten) and starts anew, with a fresh
// state, when the page returns.
const APPS = { 'giveaway-app': GiveawayApp, 'my-giveaway-games': MyGames };

let mountedRoot = null;

function syncWithPage() {
  const root = document.querySelector(
    Object.keys(APPS)
      .map((id) => `#${id}`)
      .join(),
  );
  if (root === mountedRoot) return;
  if (mountedRoot) render(null, mountedRoot);
  mountedRoot = root;
  if (!root) return;

  const App = APPS[root.id];
  root.innerHTML = '';
  render(<App payload={JSON.parse(root.dataset.giveaway)} />, root);
}

// InstantClick runs the page's scripts again on every visit; the first copy
// keeps looking after the page.
if (!window.giveawayAppStarted) {
  window.giveawayAppStarted = true;
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', syncWithPage);
  } else {
    syncWithPage();
  }
  window.InstantClick?.on('change', syncWithPage);
  window.InstantClick?.on('restore', syncWithPage);
}

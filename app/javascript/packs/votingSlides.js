// Fork-only: the admin results slideshow (admin/votings/slides.html.erb), loaded
// on its own bare layout (layouts/voting_slides). Keys: → / Space / PageDown
// next, ← / PageUp back, Home / End first / last slide, F full screen, T theme;
// a click on the right / left half of the window goes forward / back.
import {
  actionForKey,
  fromHash,
  isReveal,
  move,
  toHash,
  toggledTheme,
} from '../votingSlides/navigation';

const IDLE_AFTER_MS = 2500;
const THEME_KEY = 'votingSlidesTheme';

function initVotingSlides() {
  const root = document.querySelector('[data-slides]');
  if (!root) return;

  const slides = Array.from(root.querySelectorAll('[data-slide]'));
  const steps = slides.map((slide) => Number(slide.dataset.steps) || 1);
  const counter = root.querySelector('[data-slides-counter]');
  let position = fromHash(window.location.hash, steps);

  function show(target, { animate = false } = {}) {
    slides.forEach((slide, index) => {
      const active = index === target.slide;
      slide.classList.toggle('is-active', active);
      if (!active) return;

      // Without transitions unless this is the reveal of the current slide.
      slide.classList.toggle('is-instant', !animate);
      slide.dataset.step = String(target.step + 1);
    });
    if (counter) counter.textContent = `${target.slide + 1} / ${slides.length}`;
    position = target;

    const hash = toHash(target);
    if (window.location.hash !== hash) {
      window.history.replaceState(null, '', hash);
    }
  }

  function go(action) {
    const target = move(action, position, steps);
    show(target, { animate: isReveal(position, target) });
  }

  function toggleFullscreen() {
    if (document.fullscreenElement) {
      document.exitFullscreen();
    } else if (document.documentElement.requestFullscreen) {
      document.documentElement.requestFullscreen().catch(() => {});
    }
  }

  function toggleTheme() {
    const html = document.documentElement;
    const theme = toggledTheme(html.dataset.theme);
    html.dataset.theme = theme;
    try {
      localStorage.setItem(THEME_KEY, theme);
    } catch (_error) {
      // Private mode: the theme just isn't remembered.
    }
  }

  document.addEventListener('keydown', (event) => {
    const action = actionForKey(event);
    if (!action) return;

    event.preventDefault();
    if (action === 'fullscreen') toggleFullscreen();
    else if (action === 'theme') toggleTheme();
    else go(action);
  });

  root.addEventListener('click', (event) => {
    if (event.button !== 0) return;
    go(event.clientX >= window.innerWidth / 2 ? 'next' : 'previous');
  });

  // A hash typed into the address bar jumps there.
  window.addEventListener('hashchange', () => {
    show(fromHash(window.location.hash, steps));
  });

  // The counter, the key hint and the cursor show only while the mouse moves.
  let idleTimer;
  function wake() {
    root.classList.remove('is-idle');
    clearTimeout(idleTimer);
    idleTimer = setTimeout(() => root.classList.add('is-idle'), IDLE_AFTER_MS);
  }
  document.addEventListener('mousemove', wake);
  wake();

  show(position);
}

if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', initVotingSlides);
} else {
  initVotingSlides();
}

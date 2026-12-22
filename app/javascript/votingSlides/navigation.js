// Fork-only: navigation for the admin results slideshow (packs/votingSlides.js),
// kept free of the DOM so it can be tested on its own.
//
// A deck is described by `steps`: how many steps each slide has, e.g. [1, 2, 2]
// for the title slide and two nominations (step 1: nominees, step 2: chart).
// A position is { slide, step }, both counted from 0. The URL hash shows them
// counted from 1, as "#<slide>/<step>" ("#5/2"), the same numbers as the
// on-screen counter.

export function clamp(position, steps) {
  if (steps.length === 0) return { slide: 0, step: 0 };

  const slide = Math.min(
    Math.max(Math.trunc(position.slide) || 0, 0),
    steps.length - 1,
  );
  const step = Math.min(
    Math.max(Math.trunc(position.step) || 0, 0),
    steps[slide] - 1,
  );
  return { slide, step };
}

export function first() {
  return { slide: 0, step: 0 };
}

// The start of the last slide, so jumping there does not reveal its chart.
export function last(steps) {
  return { slide: Math.max(steps.length - 1, 0), step: 0 };
}

export function next(position, steps) {
  const { slide, step } = clamp(position, steps);
  if (step + 1 < steps[slide]) return { slide, step: step + 1 };
  if (slide + 1 < steps.length) return { slide: slide + 1, step: 0 };
  return { slide, step };
}

// Back from a slide's first step lands on the previous slide fully revealed.
export function previous(position, steps) {
  const { slide, step } = clamp(position, steps);
  if (step > 0) return { slide, step: step - 1 };
  if (slide > 0) return { slide: slide - 1, step: steps[slide - 1] - 1 };
  return { slide, step };
}

// Moving forward within the same slide plays the reveal; anything else shows
// the target state at once.
export function isReveal(from, to) {
  return from.slide === to.slide && to.step > from.step;
}

export function toHash({ slide, step }) {
  return `#${slide + 1}/${step + 1}`;
}

// "#5/2", "#5" (step 1) or anything else (the first slide), clamped to the deck.
export function fromHash(hash, steps) {
  const match = /^#?(\d+)(?:\/(\d+))?$/.exec(String(hash || '').trim());
  if (!match) return clamp(first(), steps);

  return clamp(
    { slide: Number(match[1]) - 1, step: Number(match[2] || 1) - 1 },
    steps,
  );
}

const KEY_ACTIONS = {
  ArrowRight: 'next',
  ' ': 'next',
  Spacebar: 'next',
  PageDown: 'next',
  ArrowLeft: 'previous',
  PageUp: 'previous',
  Home: 'first',
  End: 'last',
  f: 'fullscreen',
  F: 'fullscreen',
  t: 'theme',
  T: 'theme',
};

// Letter shortcuts by physical key too, so they work on any layout (on a
// Ukrainian one T types "е" and F types "а").
const CODE_ACTIONS = {
  KeyF: 'fullscreen',
  KeyT: 'theme',
};

// Moves between slides and steps, as opposed to F and T.
const NAVIGATION_ACTIONS = ['next', 'previous', 'first', 'last'];

// The action for a keydown, or null. Keys with Ctrl, Alt or Cmd stay the
// browser's (Ctrl+T, Cmd+F...). A held arrow's auto-repeat doesn't navigate,
// so it can't skip through a reveal.
export function actionForKey({ key, code, ctrlKey, altKey, metaKey, repeat }) {
  if (ctrlKey || altKey || metaKey) return null;
  const action = KEY_ACTIONS[key] || CODE_ACTIONS[code] || null;
  if (repeat && NAVIGATION_ACTIONS.includes(action)) return null;
  return action;
}

export function move(action, position, steps) {
  switch (action) {
    case 'next':
      return next(position, steps);
    case 'previous':
      return previous(position, steps);
    case 'first':
      return clamp(first(), steps);
    case 'last':
      return last(steps);
    default:
      return clamp(position, steps);
  }
}

export function toggledTheme(theme) {
  return theme === 'light' ? 'dark' : 'light';
}

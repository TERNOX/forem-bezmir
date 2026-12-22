// Fork-only: the admin results slideshow (admin/votings/slides.html.erb), loaded
// on its own bare layout (layouts/voting_slides). Keys: → / Space / PageDown
// next, ← / PageUp back, Home / End first / last slide, F full screen, T theme;
// a click on the right / left half of the window goes forward / back.
//
// Stepping forward to a nomination's chart plays the reveal (see
// votingSlides/reveal.js): the rows spin in nomination order, then stop and
// move to the top one by one from the last place to the winner. Next during
// the reveal finishes it at once; back, or leaving the slide, cancels it.
// Landing on a chart any other way (back from the next slide, a reload, a
// hash) shows it finished.
//
// The reveal ignores prefers-reduced-motion on purpose: it is a presenter-
// triggered animation shown on a stream, and the reveal is the whole point.
import {
  actionForKey,
  fromHash,
  isReveal,
  move,
  toHash,
  toggledTheme,
} from '../votingSlides/navigation';
import {
  SPIN_INTERVAL_MS,
  cell,
  finishesReveal,
  listOrder,
  revealSchedule,
  slotsOf,
  spinValue,
} from '../votingSlides/reveal';

const IDLE_AFTER_MS = 2500;
const THEME_KEY = 'votingSlidesTheme';
// A row pushed into the next column fades out, and back in at its new place
// once the rows there have moved on, rather than sliding across the chart.
const WRAP_FADE_MS = 160;

// One nomination chart and its reveal. Rows are in result order in the DOM,
// laid out by their --col / --line cell (set by the server for the final
// chart).
class Chart {
  constructor(list) {
    this.list = list;
    this.rows = Array.from(list.querySelectorAll('.slide-row'));
    this.perColumn = Number(list.dataset.perColumn) || this.rows.length || 1;
    this.spinMax = Number(list.dataset.spinMax) || 0;
    const byNeutral = this.rows
      .map((row, index) => ({ index, neutral: Number(row.dataset.neutral) }))
      .sort((a, b) => a.neutral - b.neutral || a.index - b.index);
    this.neutral = byNeutral.map(({ index }) => index);
    this.timers = [];
    this.spinner = null;
    this.running = false;
    this.startedAt = 0;
  }

  later(ms, callback) {
    this.timers.push(setTimeout(callback, ms));
  }

  // Puts every row at its place after `revealed` reveals.
  layout(revealed, { animate = false, hero = null, moveMs = 0 } = {}) {
    const slots = slotsOf(listOrder(revealed, this.neutral));
    this.rows.forEach((row, index) => {
      const target = cell(slots[index], this.perColumn);
      const column = Number(row.style.getPropertyValue('--col')) || 0;
      if (animate && row !== hero && column !== target.column) {
        this.wrap(row, target, moveMs);
      } else {
        setCell(row, target);
      }
    });
  }

  wrap(row, target, moveMs) {
    row.classList.add('is-fading');
    this.later(Math.max(WRAP_FADE_MS, moveMs), () => {
      row.classList.add('is-jumping');
      setCell(row, target);
      // Applies the jump before the transitions come back.
      void row.offsetWidth; // eslint-disable-line no-void
      row.classList.remove('is-jumping', 'is-fading');
    });
  }

  // Step 2 entered with the reveal: the neutral list, all numbers spinning.
  start() {
    this.stop();
    const { times, moveDelay, moveMs } = revealSchedule(this.rows.length);
    this.running = true;
    this.startedAt = performance.now();
    this.list.style.setProperty('--move-ms', `${moveMs}ms`);
    this.rows.forEach((row) => row.classList.add('is-pending'));
    this.layout(0);
    this.spin();
    this.spinner = setInterval(() => this.spin(), SPIN_INTERVAL_MS);

    const last = this.rows.length - 1;
    times.forEach((at, revealed) => {
      const row = this.rows[last - revealed];
      this.later(at, () => {
        row.classList.remove('is-pending');
        if (!this.list.querySelector('.is-pending')) this.stopSpinning();
      });
      this.later(at + moveDelay, () => {
        row.classList.add('is-moving');
        this.layout(revealed + 1, { animate: true, hero: row, moveMs });
      });
      this.later(at + moveDelay + moveMs, () => {
        row.classList.remove('is-moving');
        if (revealed === last) this.running = false;
      });
    });
  }

  spin() {
    this.rows.forEach((row) => {
      if (!row.classList.contains('is-pending')) return;
      const figure = row.querySelector('.slide-row__spin');
      if (figure) {
        figure.textContent = String(
          spinValue(this.spinMax, Number(row.dataset.value)),
        );
      }
    });
  }

  stopSpinning() {
    clearInterval(this.spinner);
    this.spinner = null;
  }

  // Cancels the reveal and leaves the final chart.
  stop() {
    this.timers.forEach(clearTimeout);
    this.timers = [];
    this.stopSpinning();
    this.running = false;
    this.rows.forEach((row) =>
      row.classList.remove(
        'is-pending',
        'is-moving',
        'is-fading',
        'is-jumping',
      ),
    );
    this.layout(this.rows.length);
  }
}

function setCell(row, { column, line }) {
  row.style.setProperty('--col', String(column));
  row.style.setProperty('--line', String(line));
}

function initVotingSlides() {
  const root = document.querySelector('[data-slides]');
  if (!root) return;

  const slides = Array.from(root.querySelectorAll('[data-slide]'));
  const steps = slides.map((slide) => Number(slide.dataset.steps) || 1);
  const charts = slides.map((slide) => {
    const list = slide.querySelector('[data-chart]');
    return list ? new Chart(list) : null;
  });
  const counter = root.querySelector('[data-slides-counter]');
  let position = fromHash(window.location.hash, steps);
  let revealing = null;

  function show(target, { animate = false } = {}) {
    if (revealing) {
      revealing.stop();
      revealing = null;
    }

    slides.forEach((slide, index) => {
      const active = index === target.slide;
      slide.classList.toggle('is-active', active);
      if (!active) return;

      const chart = charts[index];
      if (animate && chart && target.step === 1) {
        // The neutral list is set up without transitions, then the chart
        // fades in over the covers and the reveal runs.
        slide.classList.add('is-instant');
        chart.start();
        void slide.offsetWidth; // eslint-disable-line no-void
        revealing = chart;
      }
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

  // Next during a reveal finishes it at once (unless it comes right after the
  // press that started it); the next one moves on.
  function finishReveal() {
    const slide = slides[position.slide];
    slide.classList.add('is-instant');
    revealing.stop();
    revealing = null;
  }

  function go(action) {
    if (action === 'next' && revealing && revealing.running) {
      if (finishesReveal(performance.now() - revealing.startedAt)) {
        finishReveal();
      }
      return;
    }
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

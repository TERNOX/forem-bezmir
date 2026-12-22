// Fork-only: the step 2 reveal of the admin results slideshow
// (packs/votingSlides.js), kept free of the DOM so it can be tested on its own.
//
// A nomination's chart rows are indexed in result order: 0 is the 1st place,
// n - 1 the last. The reveal starts with every row in nomination order (the
// "neutral" order, which gives nothing away) showing a spinning number, then
// reveals the rows one at a time from the last place to the 1st. A revealed
// row moves to the top of the list, above the rows revealed before it, so the
// list is always the revealed rows in result order followed by the rows still
// spinning, in nomination order.

// The spinning list alone, before the first row (the last place) is revealed.
export const REVEAL_LEAD_IN_MS = 1800;
// The wait before each next row's reveal, in ms at full speed: REVEAL_STEP_MS
// times a weight. The whole reveal (up to the winner, lead-in included) is
// capped at REVEAL_MAX_MS, so a long chart goes proportionally faster.
export const REVEAL_STEP_MS = 3000;
export const REVEAL_MAX_MS = 30000;
// The 3rd and 2nd places (the last three reveals but the winner)...
export const REVEAL_PODIUM_WEIGHT = 1.3;
// ...and a longer beat before the winner.
export const REVEAL_WINNER_WEIGHT = 1.7;
// After its number stops, a row waits this share of a step, then moves to the
// top in REVEAL_MOVE_SHARE of a step (between the two bounds).
export const REVEAL_MOVE_DELAY_SHARE = 0.15;
export const REVEAL_MOVE_SHARE = 0.4;
export const REVEAL_MOVE_MIN_MS = 450;
export const REVEAL_MOVE_MAX_MS = 1100;
// How often the spinning numbers change.
export const SPIN_INTERVAL_MS = 90;
// "Next" this soon after the reveal starts is taken for a double press or
// double click and ignored; later it finishes the reveal at once.
export const REVEAL_NEXT_GUARD_MS = 700;

// The weight of the wait before reveal `index` (0 = the last place, revealed
// first) of `count`. The first reveal comes after the fixed lead-in instead.
export function revealWeight(index, count) {
  if (index <= 0) return 0;
  if (index === count - 1) return REVEAL_WINNER_WEIGHT;
  if (index >= count - 3) return REVEAL_PODIUM_WEIGHT;
  return 1;
}

// When each row is revealed, in ms from the start of the reveal: times[0] is
// the last place, times[count - 1] the winner. `step` is the length of a
// weight-1 wait; `moveDelay` / `moveMs` time a row's move to the top; `end` is
// when the winner has settled.
export function revealSchedule(count) {
  const n = Math.max(Math.trunc(count) || 0, 0);
  const weights = Array.from({ length: n }, (_, index) =>
    revealWeight(index, n),
  );
  const total = weights.reduce((sum, weight) => sum + weight, 0);
  const step =
    total > 0
      ? Math.min(REVEAL_STEP_MS, (REVEAL_MAX_MS - REVEAL_LEAD_IN_MS) / total)
      : REVEAL_STEP_MS;

  let at = REVEAL_LEAD_IN_MS;
  const times = weights.map((weight) => {
    at += weight * step;
    return Math.round(at);
  });
  const moveDelay = Math.round(step * REVEAL_MOVE_DELAY_SHARE);
  const moveMs = Math.round(
    Math.min(
      Math.max(step * REVEAL_MOVE_SHARE, REVEAL_MOVE_MIN_MS),
      REVEAL_MOVE_MAX_MS,
    ),
  );
  const end = n > 0 ? times[n - 1] + moveDelay + moveMs : 0;
  return { step: Math.round(step), times, moveDelay, moveMs, end };
}

// Whether "next" `elapsed` ms into a running reveal finishes it (true) or is
// ignored as part of the press that started it (false).
export function finishesReveal(elapsed) {
  return elapsed >= REVEAL_NEXT_GUARD_MS;
}

// The list top to bottom (row indices) once `revealed` rows have been
// revealed. `neutral` is every row index in nomination order.
export function listOrder(revealed, neutral) {
  const n = neutral.length;
  const k = Math.min(Math.max(Math.trunc(revealed) || 0, 0), n);
  const top = Array.from({ length: k }, (_, index) => n - k + index);
  return top.concat(neutral.filter((row) => row < n - k));
}

// slots[row] = the row's position in `order` (0 = the top).
export function slotsOf(order) {
  const slots = new Array(order.length);
  order.forEach((row, slot) => {
    slots[row] = slot;
  });
  return slots;
}

// A position's cell: positions run down the first column, then the second.
export function cell(slot, perColumn) {
  const size = Math.max(Math.trunc(perColumn) || 1, 1);
  return { column: Math.floor(slot / size), line: slot % size };
}

// A spinning number: a whole number from 0 to `max`, never the row's real
// figure `real` (unless 0 is the only choice). `rng` returns [0, 1).
export function spinValue(max, real, rng = Math.random) {
  const top = Math.max(Math.trunc(max) || 0, 0);
  if (top === 0) return 0;

  const value = Math.min(Math.floor(rng() * (top + 1)), top);
  if (value !== real) return value;
  // Any other value of the range.
  return (value + 1 + Math.min(Math.floor(rng() * top), top - 1)) % (top + 1);
}

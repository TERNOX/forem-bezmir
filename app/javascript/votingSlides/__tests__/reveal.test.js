import {
  REVEAL_LEAD_IN_MS,
  REVEAL_MAX_MS,
  REVEAL_NEXT_GUARD_MS,
  REVEAL_PODIUM_WEIGHT,
  REVEAL_STEP_MS,
  REVEAL_WINNER_WEIGHT,
  cell,
  finishesReveal,
  listOrder,
  revealSchedule,
  revealWeight,
  slotsOf,
  spinValue,
} from '../reveal';

const gaps = (times) => times.map((at, index) => at - (times[index - 1] || 0));

describe('voting slides reveal', () => {
  describe('revealSchedule', () => {
    it('gives a short chart three seconds a row, more to the podium and the winner', () => {
      const { step, times, end } = revealSchedule(5);
      expect(step).toBe(REVEAL_STEP_MS);
      expect(times).toEqual([1800, 4800, 8700, 12600, 17700]);
      expect(gaps(times)).toEqual([
        REVEAL_LEAD_IN_MS,
        ...[
          1,
          REVEAL_PODIUM_WEIGHT,
          REVEAL_PODIUM_WEIGHT,
          REVEAL_WINNER_WEIGHT,
        ].map((weight) => Math.round(weight * REVEAL_STEP_MS)),
      ]);
      expect(end).toBeGreaterThan(times[4]);
    });

    it('caps the reveal at about thirty seconds, lead-in included', () => {
      [10, 13, 22, 24].forEach((count) => {
        const { times } = revealSchedule(count);
        expect(times).toHaveLength(count);
        expect(times[0]).toBe(REVEAL_LEAD_IN_MS);
        expect(times[count - 1]).toBeLessThanOrEqual(REVEAL_MAX_MS);
        expect(times[count - 1]).toBeGreaterThan(REVEAL_MAX_MS - 10);
      });
      expect(revealSchedule(10).step).toBe(2738);
      expect(revealSchedule(22).step).toBe(1265);
    });

    it('waits longest before the winner, and longer for the podium than the rest', () => {
      const g = gaps(revealSchedule(22).times);
      expect(g[21]).toBeGreaterThan(g[20]);
      expect(g[20]).toBeGreaterThan(g[10]);
      // Equal waits, give or take the rounding to whole ms.
      expect(Math.abs(g[19] - g[20])).toBeLessThanOrEqual(1);
      expect(Math.abs(g[18] - g[10])).toBeLessThanOrEqual(1);
    });

    it('lets a row settle before the next one is revealed', () => {
      [1, 3, 10, 24].forEach((count) => {
        const { step, moveDelay, moveMs, times } = revealSchedule(count);
        expect(moveDelay + moveMs).toBeLessThan(step);
        expect(times).toEqual([...times].sort((a, b) => a - b));
      });
    });

    it('reveals a lone row after the lead-in and handles no rows', () => {
      expect(revealWeight(0, 1)).toBe(0);
      expect(revealSchedule(1).times).toEqual([REVEAL_LEAD_IN_MS]);
      expect(revealSchedule(0)).toMatchObject({ times: [], end: 0 });
    });
  });

  describe('finishesReveal', () => {
    it('ignores a next that comes right after the one that started the reveal', () => {
      expect(REVEAL_NEXT_GUARD_MS).toBe(700);
      expect(finishesReveal(0)).toBe(false);
      expect(finishesReveal(150)).toBe(false);
      expect(finishesReveal(699)).toBe(false);
    });

    it('lets a later next finish the reveal', () => {
      expect(finishesReveal(700)).toBe(true);
      expect(finishesReveal(1150)).toBe(true);
      expect(finishesReveal(25000)).toBe(true);
    });
  });

  describe('listOrder', () => {
    // Result order 0..4 (0 is the winner); nomination order 3, 0, 4, 1, 2.
    const neutral = [3, 0, 4, 1, 2];

    it('starts in nomination order', () => {
      expect(listOrder(0, neutral)).toEqual(neutral);
    });

    it('puts each revealed row on top, the spinning ones below in nomination order', () => {
      expect(listOrder(1, neutral)).toEqual([4, 3, 0, 1, 2]);
      expect(listOrder(2, neutral)).toEqual([3, 4, 0, 1, 2]);
      expect(listOrder(3, neutral)).toEqual([2, 3, 4, 0, 1]);
      expect(listOrder(4, neutral)).toEqual([1, 2, 3, 4, 0]);
    });

    it('ends in result order and clamps the count', () => {
      expect(listOrder(5, neutral)).toEqual([0, 1, 2, 3, 4]);
      expect(listOrder(9, neutral)).toEqual([0, 1, 2, 3, 4]);
      expect(listOrder(-1, neutral)).toEqual(neutral);
    });

    it('maps rows to their slots', () => {
      expect(slotsOf([4, 3, 0, 1, 2])).toEqual([2, 3, 4, 1, 0]);
    });
  });

  describe('cell', () => {
    it('runs down the first column, then the second', () => {
      expect([0, 6, 7, 12].map((slot) => cell(slot, 7))).toEqual([
        { column: 0, line: 0 },
        { column: 0, line: 6 },
        { column: 1, line: 0 },
        { column: 1, line: 5 },
      ]);
      expect(cell(3, 0)).toEqual({ column: 3, line: 0 });
    });
  });

  describe('spinValue', () => {
    const sequence = (...values) => {
      let index = 0;
      return () => values[index++ % values.length];
    };

    it('picks a whole number from 0 to the top figure', () => {
      expect(spinValue(40, 7, sequence(0))).toBe(0);
      expect(spinValue(40, 7, sequence(0.5))).toBe(20);
      expect(spinValue(40, 7, sequence(0.9999))).toBe(40);
    });

    it('never shows the real figure', () => {
      expect(spinValue(40, 20, sequence(0.5, 0))).toBe(21);
      expect(spinValue(40, 40, sequence(0.9999, 0.9999))).toBe(39);
      expect(spinValue(1, 1, sequence(0.9))).toBe(0);
      for (let i = 0; i < 500; i += 1) {
        expect(spinValue(3, 2)).not.toBe(2);
      }
    });

    it('stays at 0 without a top figure', () => {
      expect(spinValue(0, 0)).toBe(0);
      expect(spinValue(undefined, 3)).toBe(0);
    });
  });
});

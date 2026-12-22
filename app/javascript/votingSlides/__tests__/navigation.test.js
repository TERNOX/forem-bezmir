import {
  actionForKey,
  clamp,
  fromHash,
  isReveal,
  last,
  move,
  next,
  previous,
  toHash,
  toggledTheme,
} from '../navigation';

// A title slide and three nominations with two steps each.
const steps = [1, 2, 2, 2];

describe('voting slides navigation', () => {
  it('steps through a nomination before moving to the next slide', () => {
    let position = { slide: 0, step: 0 };
    const seen = [];
    for (let i = 0; i < 8; i += 1) {
      seen.push(toHash(position));
      position = next(position, steps);
    }
    expect(seen).toEqual([
      '#1/1',
      '#2/1',
      '#2/2',
      '#3/1',
      '#3/2',
      '#4/1',
      '#4/2',
      '#4/2',
    ]);
  });

  it('goes back step by step, landing on the previous slide fully revealed', () => {
    expect(previous({ slide: 3, step: 1 }, steps)).toEqual({
      slide: 3,
      step: 0,
    });
    expect(previous({ slide: 3, step: 0 }, steps)).toEqual({
      slide: 2,
      step: 1,
    });
    expect(previous({ slide: 1, step: 0 }, steps)).toEqual({
      slide: 0,
      step: 0,
    });
  });

  it('stays put at both ends', () => {
    expect(previous({ slide: 0, step: 0 }, steps)).toEqual({
      slide: 0,
      step: 0,
    });
    expect(next({ slide: 3, step: 1 }, steps)).toEqual({ slide: 3, step: 1 });
  });

  it('jumps to the first slide and to the start of the last one', () => {
    expect(move('first', { slide: 2, step: 1 }, steps)).toEqual({
      slide: 0,
      step: 0,
    });
    expect(move('last', { slide: 1, step: 0 }, steps)).toEqual({
      slide: 3,
      step: 0,
    });
    expect(last([])).toEqual({ slide: 0, step: 0 });
  });

  it('clamps out-of-range positions to the deck', () => {
    expect(clamp({ slide: 9, step: 9 }, steps)).toEqual({ slide: 3, step: 1 });
    expect(clamp({ slide: -2, step: 4 }, steps)).toEqual({
      slide: 0,
      step: 0,
    });
    expect(clamp({ slide: 'x', step: undefined }, steps)).toEqual({
      slide: 0,
      step: 0,
    });
    expect(clamp({ slide: 2, step: 1 }, [])).toEqual({ slide: 0, step: 0 });
  });

  it('round-trips positions through the URL hash', () => {
    [
      { slide: 0, step: 0 },
      { slide: 2, step: 1 },
      { slide: 3, step: 0 },
    ].forEach((position) => {
      expect(fromHash(toHash(position), steps)).toEqual(position);
    });
    expect(toHash({ slide: 4, step: 1 })).toBe('#5/2');
  });

  it('reads short, out-of-range and broken hashes', () => {
    expect(fromHash('#3', steps)).toEqual({ slide: 2, step: 0 });
    expect(fromHash('#40/2', steps)).toEqual({ slide: 3, step: 1 });
    expect(fromHash('#1/2', steps)).toEqual({ slide: 0, step: 0 });
    expect(fromHash('#0/0', steps)).toEqual({ slide: 0, step: 0 });
    expect(fromHash('', steps)).toEqual({ slide: 0, step: 0 });
    expect(fromHash('#results', steps)).toEqual({ slide: 0, step: 0 });
    expect(fromHash(undefined, steps)).toEqual({ slide: 0, step: 0 });
  });

  it('plays the reveal only when moving forward within a slide', () => {
    expect(isReveal({ slide: 2, step: 0 }, { slide: 2, step: 1 })).toBe(true);
    expect(isReveal({ slide: 2, step: 1 }, { slide: 2, step: 0 })).toBe(false);
    expect(isReveal({ slide: 2, step: 1 }, { slide: 3, step: 0 })).toBe(false);
    expect(isReveal({ slide: 3, step: 0 }, { slide: 2, step: 1 })).toBe(false);
  });

  it('maps keys to actions and leaves modified keys to the browser', () => {
    expect(
      ['ArrowRight', ' ', 'PageDown', 'ArrowLeft', 'PageUp', 'Home', 'End'].map(
        (key) => actionForKey({ key }),
      ),
    ).toEqual([
      'next',
      'next',
      'next',
      'previous',
      'previous',
      'first',
      'last',
    ]);
    expect(actionForKey({ key: 'f' })).toBe('fullscreen');
    expect(actionForKey({ key: 'T' })).toBe('theme');
    expect(actionForKey({ key: 't', ctrlKey: true })).toBeNull();
    expect(actionForKey({ key: 'f', metaKey: true })).toBeNull();
    expect(actionForKey({ key: 'Enter' })).toBeNull();
  });

  it('matches the letter shortcuts by physical key on other layouts', () => {
    expect(actionForKey({ key: 'е', code: 'KeyT' })).toBe('theme');
    expect(actionForKey({ key: 'а', code: 'KeyF' })).toBe('fullscreen');
    expect(actionForKey({ key: 'е', code: 'KeyT', ctrlKey: true })).toBeNull();
    expect(actionForKey({ key: 'а', code: 'KeyF', ctrlKey: true })).toBeNull();
    expect(actionForKey({ key: 'х', code: 'KeyX' })).toBeNull();
  });

  it('ignores the auto-repeat of a held navigation key', () => {
    [
      'ArrowRight',
      ' ',
      'PageDown',
      'ArrowLeft',
      'PageUp',
      'Home',
      'End',
    ].forEach((key) => {
      expect(actionForKey({ key, repeat: true })).toBeNull();
      expect(actionForKey({ key, repeat: false })).not.toBeNull();
    });
    // Not the letter shortcuts, whose repeat is harmless.
    expect(actionForKey({ key: 't', code: 'KeyT', repeat: true })).toBe(
      'theme',
    );
    expect(actionForKey({ key: 'f', repeat: true })).toBe('fullscreen');
  });

  it('toggles between the dark and light themes', () => {
    expect(toggledTheme('dark')).toBe('light');
    expect(toggledTheme(undefined)).toBe('light');
    expect(toggledTheme('light')).toBe('dark');
  });
});

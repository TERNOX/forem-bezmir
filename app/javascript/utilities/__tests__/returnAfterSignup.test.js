import {
  RETURN_AFTER_SIGNUP_KEY,
  RETURN_AFTER_SIGNUP_MAX_AGE,
  clearReturnAfterSignup,
  isSameSitePath,
  readReturnAfterSignup,
  rememberReturnAfterSignup,
} from '@utilities/returnAfterSignup';

const store = (value) =>
  window.localStorage.setItem(RETURN_AFTER_SIGNUP_KEY, JSON.stringify(value));
const ago = (ms) => new Date(Date.now() - ms).toISOString();

describe('returnAfterSignup', () => {
  beforeEach(() => window.localStorage.clear());
  afterEach(() => jest.restoreAllMocks());

  it('remembers a path with its source and reads it back', () => {
    rememberReturnAfterSignup('/game2026', 'voting:game2026');

    const marker = readReturnAfterSignup();
    expect(marker.path).toBe('/game2026');
    expect(marker.source).toBe('voting:game2026');
    expect(Date.parse(marker.time)).toBeLessThanOrEqual(Date.now());
  });

  it('clears the marker', () => {
    rememberReturnAfterSignup('/game2026', 'voting:game2026');
    clearReturnAfterSignup();

    expect(window.localStorage.getItem(RETURN_AFTER_SIGNUP_KEY)).toBeNull();
    expect(readReturnAfterSignup()).toBeNull();
  });

  it('accepts a marker up to 24 hours old and no older', () => {
    store({
      path: '/vote/goty',
      source: 'voting:goty',
      time: ago(23 * 3600e3),
    });
    expect(readReturnAfterSignup()?.path).toBe('/vote/goty');

    store({
      path: '/vote/goty',
      source: 'voting:goty',
      time: ago(RETURN_AFTER_SIGNUP_MAX_AGE + 1000),
    });
    expect(readReturnAfterSignup()).toBeNull();
  });

  it.each([
    ['a missing time', { path: '/vote/goty' }],
    ['an invalid time', { path: '/vote/goty', time: 'yesterday-ish' }],
    ['a numeric time', { path: '/vote/goty', time: Date.now() }],
    [
      'a time in the future',
      { path: '/vote/goty', time: new Date(Date.now() + 3600e3).toISOString() },
    ],
    ['a missing path', { time: ago(0) }],
    ['a relative path', { path: 'vote/goty', time: ago(0) }],
    ['an absolute URL', { path: 'https://evil.example/x', time: ago(0) }],
    ['a protocol-relative URL', { path: '//evil.example/x', time: ago(0) }],
    ['a backslash host', { path: '/\\evil.example/x', time: ago(0) }],
    ['a tab trick', { path: '/\t/evil.example/x', time: ago(0) }],
    ['a javascript: URL', { path: 'javascript:alert(1)', time: ago(0) }],
    ['a non-string path', { path: ['/vote/goty'], time: ago(0) }],
  ])('ignores a marker with %s', (_name, value) => {
    store(value);
    expect(readReturnAfterSignup()).toBeNull();
  });

  it.each([['not json {'], ['null'], ['"/vote/goty"'], ['42']])(
    'ignores garbage %p',
    (raw) => {
      window.localStorage.setItem(RETURN_AFTER_SIGNUP_KEY, raw);
      expect(readReturnAfterSignup()).toBeNull();
    },
  );

  it('does not store a path that is not same-site', () => {
    rememberReturnAfterSignup('//evil.example', 'voting:goty');
    expect(window.localStorage.getItem(RETURN_AFTER_SIGNUP_KEY)).toBeNull();
  });

  it('never throws when storage is unavailable', () => {
    const broken = () => {
      throw new Error('SecurityError');
    };
    jest.spyOn(Storage.prototype, 'getItem').mockImplementation(broken);
    jest.spyOn(Storage.prototype, 'setItem').mockImplementation(broken);
    jest.spyOn(Storage.prototype, 'removeItem').mockImplementation(broken);

    expect(() =>
      rememberReturnAfterSignup('/vote/goty', 'voting:goty'),
    ).not.toThrow();
    expect(readReturnAfterSignup()).toBeNull();
    expect(() => clearReturnAfterSignup()).not.toThrow();
  });

  it('checks same-site paths', () => {
    expect(isSameSitePath('/')).toBe(true);
    expect(isSameSitePath('/vote/goty?x=1')).toBe(true);
    expect(isSameSitePath('//host')).toBe(false);
    expect(isSameSitePath('/\\host')).toBe(false);
    expect(isSameSitePath('')).toBe(false);
    expect(isSameSitePath(null)).toBe(false);
  });
});

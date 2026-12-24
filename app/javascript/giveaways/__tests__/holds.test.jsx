import fs from 'fs';
import path from 'path';
import yaml from 'js-yaml';
import { h } from 'preact';
import {
  act,
  fireEvent,
  render,
  screen,
  within,
} from '@testing-library/preact';
import '@testing-library/jest-dom';
import { GiveawayApp } from '../GiveawayApp';
import { request } from '@utilities/http';

// The cards are kept for the member for a few minutes, and other members' cards are
// kept for them.
jest.mock('@utilities/http', () => ({ request: jest.fn() }));

const stringsOf = (locale) =>
  yaml.load(
    fs.readFileSync(
      path.resolve(
        __dirname,
        `../../../../config/locales/giveaways/${locale}.yml`,
      ),
      'utf8',
    ),
  )[locale].views.giveaways.app;

const card = (itemId, extra) => ({
  itemId,
  title: `Game ${itemId}`,
  imageUrl: null,
  placeholderTone: 1,
  platform: 'steam',
  delivery: 'key',
  storeUrl: 'https://store.example/1',
  available: true,
  ...extra,
});
const cards = (...ids) => ids.map((id) => card(id));

const stateWith = (pool, extra) => ({
  signedIn: true,
  eligible: true,
  reason: null,
  reputation: 10,
  minReputation: 5,
  phase: 'open',
  awards: [],
  pool: {
    started: true,
    offer: cards(1, 2, 3),
    offerStale: false,
    holdSeconds: 180,
    holdOver: false,
    busySeconds: null,
    rerollsUsed: 0,
    rerollsLeft: 2,
    rerollsLeftToday: 2,
    rerollsAllowance: 2,
    noOtherGames: false,
    awardsUsed: 0,
    awardsAllowed: 1,
    extraOpensAt: null,
    ...pool,
  },
  ...extra,
});
const ok = (state) => [200, state];
const crowded = (busySeconds = 80) =>
  stateWith({ offer: [], holdSeconds: null, busySeconds, noOtherGames: true });
const free = () =>
  stateWith({ offer: [], holdSeconds: null, offerStale: true });

// Answers in turn per address; the last one stays.
let answers;
let calls;
let visibility;

const named = (name) => calls.filter((call) => call === name).length;
const settle = async () => {
  for (let i = 0; i < 20; i += 1) await Promise.resolve();
};
// Second by second: the page is drawn anew at the end of every act.
const pass = async (seconds) => {
  for (let i = 0; i < seconds; i += 1) {
    await act(async () => {
      jest.advanceTimersByTime(1000);
      await settle();
    });
  }
  // What the page asked for in the end.
  await act(settle);
};
// The clock goes on, but no timer runs, as in a computer that sleeps.
const sleep = (seconds) =>
  jest.setSystemTime(new Date(Date.now() + seconds * 1000));
const look = (value) =>
  act(async () => {
    visibility = value;
    document.dispatchEvent(new Event('visibilitychange'));
    await settle();
  });

const open = async (payload) => {
  const page = render(
    <GiveawayApp
      payload={{
        giveaway: {
          slug: 'winter',
          url: '/giveaways/winter',
          opensAt: null,
          closesAt: null,
          rerollsDaily: false,
          holdMinutes: 3,
          ...payload?.giveaway,
        },
        strings: stringsOf(payload?.locale ?? 'en'),
        locale: payload?.locale ?? 'en',
        tiers: [],
        preview: payload?.preview ?? null,
        keyInEmail: false,
        myGamesUrl: '/giveaways/mine',
        badgesUrl: '/badges',
        creditsUrl: '/credits',
      }}
    />,
  );
  await act(settle);
  await act(settle);
  return page;
};
const press = (name) =>
  act(async () => {
    fireEvent.click(screen.getByRole('button', { name }));
    await settle();
  });

const HOLD_OVER = /^The time to choose is over/;
const BUSY = 'Other members are choosing from all the games right now';

beforeEach(() => {
  jest.useFakeTimers();
  jest.spyOn(Math, 'random').mockReturnValue(0);
  visibility = 'visible';
  jest
    .spyOn(document, 'visibilityState', 'get')
    .mockImplementation(() => visibility);
  calls = [];
  request.mockReset();
  request.mockImplementation(async (url) => {
    const name = url.split('/').pop();
    calls.push(name);
    const queue = answers[name] || [];
    const answer = queue.length > 1 ? queue.shift() : queue[0];
    if (!answer) throw new Error(`Unexpected request to ${url}`);
    const [status, data] = answer;
    return { status, ok: status < 400, json: async () => data };
  });
});
afterEach(() => {
  jest.restoreAllMocks();
  jest.useRealTimers();
});

describe('the time to choose', () => {
  it('runs down on the page and ends with a warning, without a request', async () => {
    answers = { state: [ok(stateWith())] };
    await open();
    expect(screen.getByRole('timer')).toHaveTextContent('3:00');
    await pass(19);
    expect(screen.getByRole('timer')).toHaveTextContent('2:41');

    await pass(130);
    expect(screen.getByRole('timer')).toHaveTextContent('0:31');
    expect(screen.queryByText(/^Less than 30 seconds/)).toBeNull();
    await pass(1);
    expect(
      screen.getByText(/^Less than 30 seconds/).closest('[role="status"]'),
    ).not.toBeNull();
    // The running number is not read out.
    expect(
      screen.getByRole('timer').closest('[role="status"], [aria-live]'),
    ).toBeNull();

    await pass(30);
    expect(screen.queryByRole('timer')).toBeNull();
    expect(
      screen.getByText(HOLD_OVER).closest('[role="status"]'),
    ).not.toBeNull();
    expect(
      screen.getByRole('button', { name: 'Take: Game 1' }),
    ).toHaveAttribute('aria-disabled', 'false');
    expect(screen.getByRole('button', { name: 'Reroll' })).toHaveAttribute(
      'aria-disabled',
      'false',
    );
    await pass(600);
    expect(calls).toEqual(['state']);
  });

  it('is right after the computer slept or the tab was in the background', async () => {
    answers = { state: [ok(stateWith())] };
    await open();
    sleep(10);
    await look('visible');
    expect(screen.getByRole('timer')).toHaveTextContent('2:50');

    await look('hidden');
    // Still "kept" in this answer: the page's own clock is enough.
    answers.state = [[500, null]];
    sleep(300);
    await look('visible');
    expect(screen.getByText(HOLD_OVER)).toBeVisible();
  });

  it('shows the warning when the server says that the time is over', async () => {
    answers = { state: [ok(stateWith({ holdSeconds: null, holdOver: true }))] };
    await open();
    expect(screen.getByText(HOLD_OVER)).toBeVisible();
    expect(screen.queryByRole('timer')).toBeNull();
    expect(screen.getByRole('button', { name: 'Take: Game 1' })).toBeVisible();
  });

  it('shows nothing when the cards are not kept', async () => {
    answers = { state: [ok(stateWith({ holdSeconds: null }))] };
    await open();
    expect(screen.queryByRole('timer')).toBeNull();
    expect(screen.queryByText(HOLD_OVER)).toBeNull();
  });

  it('starts anew with the cards of a reroll', async () => {
    answers = {
      state: [ok(stateWith())],
      reroll: [ok(stateWith({ offer: cards(4, 5, 6), rerollsUsed: 1 }))],
    };
    await open();
    await pass(200);
    await press('Reroll');
    expect(screen.getByRole('timer')).toHaveTextContent('3:00');
    expect(screen.queryByText(HOLD_OVER)).toBeNull();
  });

  it('is in the question too, and running out leaves the question open', async () => {
    answers = { state: [ok(stateWith({ holdSeconds: 40 }))] };
    await open();
    await press('Take: Game 2');
    const dialog = screen.getByRole('dialog');
    await pass(5);
    expect(within(dialog).getByRole('timer')).toHaveTextContent('0:35');
    // Told once, though the timer is on the screen twice.
    await pass(10);
    expect(screen.getAllByText(/^Less than 30 seconds/)).toHaveLength(1);
    await pass(25);
    expect(within(dialog).getByText(HOLD_OVER)).toBeVisible();
    expect(
      within(dialog).getByRole('button', { name: 'Yes, take it' }),
    ).toHaveAttribute('aria-disabled', 'false');
  });

  it('says that somebody else is choosing the game now', async () => {
    const after = stateWith({ offer: cards(4, 2, 3) });
    answers = {
      state: [ok(stateWith({ holdSeconds: null, holdOver: true }))],
      claim: [[409, { ...after, error: 'on_hold' }]],
    };
    await open();
    await press('Take: Game 1');
    await press('Yes, take it');
    expect(
      screen.getByText(
        'Somebody else is choosing “Game 1” right now. No reroll was spent, choose another game.',
      ),
    ).toBeVisible();
    expect(screen.getByRole('timer')).toHaveTextContent('3:00');
  });
});

describe('what changed on the cards', () => {
  const stale = (pool) =>
    stateWith({ offerStale: true, holdSeconds: null, ...pool });

  it.each([
    [
      cards(1, 2, 3),
      cards(1, 4, 3),
      /^Some games are no longer available. Your cards now: Game 1, Game 4, Game 3/,
    ],
    [cards(1), cards(1, 2, 3), 'New cards: Game 2, Game 3.'],
  ])('is said', async (before, after, text) => {
    answers = {
      state: [ok(stale({ offer: before }))],
      offer: [ok(stateWith({ offer: after }))],
    };
    await open();
    expect(named('offer')).toBe(1);
    expect(screen.getByText(text)).toBeVisible();
  });

  it('is not said when only the time to choose started', async () => {
    answers = { state: [ok(stale())], offer: [ok(stateWith())] };
    await open();
    expect(named('offer')).toBe(1);
    expect(screen.getByRole('timer')).toBeVisible();
    expect(screen.queryByText(/Some games|New cards/)).toBeNull();
  });

  it('waits until the member looks at the page', async () => {
    visibility = 'hidden';
    answers = { state: [ok(stale())], offer: [ok(stateWith())] };
    await open();
    await pass(60);
    expect(named('offer')).toBe(0);
    await look('visible');
    expect(named('offer')).toBe(1);
  });
});

describe('looking a game up', () => {
  it('is one click away on every card', async () => {
    const dredge = card(1, { title: 'Dredge & Co' });
    answers = { state: [ok(stateWith({ offer: [dredge, card(2)] }))] };
    await open({ locale: 'uk' });
    const link = screen.getByRole('link', { name: /^Погуглити.*Dredge & Co/ });
    expect(link).toHaveAttribute(
      'href',
      `https://www.google.com/search?q=${encodeURIComponent('Dredge & Co гра')}`,
    );
    expect(link).toHaveAttribute('target', '_blank');
    expect(link).toHaveAttribute('rel', 'noopener noreferrer');
    expect(link).toHaveAccessibleName(/відкриється в новій вкладці/);
    expect(screen.getAllByRole('link', { name: /^Погуглити/ })).toHaveLength(2);
    expect(
      screen.getByRole('heading', { name: 'Dredge & Co' }).closest('a, button'),
    ).toBeNull();
  });

  it('works on the examples for managers', async () => {
    answers = {
      state: [
        ok({ ...stateWith(), eligible: false, reason: 'draft', pool: null }),
      ],
    };
    await open({ preview: cards(1, 2) });
    expect(screen.getAllByRole('link', { name: /^Google it/ })).toHaveLength(2);
    expect(screen.getAllByRole('link', { name: /^Store page/ })).toHaveLength(
      2,
    );
  });
});

describe('when others are choosing from all the games', () => {
  it('says so, counts down and asks once by itself', async () => {
    answers = {
      state: [ok(crowded(80))],
      offer: [ok(crowded(60)), ok(stateWith())],
    };
    await open();
    expect(screen.getByRole('heading', { name: BUSY })).toBeVisible();
    expect(screen.getByText(/^Come back in 2–3 minutes/)).toBeVisible();
    expect(
      screen.getByText('The next game may be free in 1:20.'),
    ).toBeVisible();
    expect(screen.queryByText(/There are no other games left/)).toBeNull();

    // The state says the same all the time.
    answers.state = [[500, null]];
    await pass(79);
    expect(named('offer')).toBe(0);
    await pass(2);
    expect(named('offer')).toBe(1);
    expect(screen.getByRole('heading', { name: BUSY })).toBeVisible();

    await pass(62);
    expect(named('offer')).toBe(2);
    expect(screen.getByRole('timer')).toHaveTextContent(/2:5\d|3:00/);
  });

  it('asks at once when a look at the state shows a free game', async () => {
    answers = {
      state: [ok(crowded(170)), ok(crowded(155)), ok(free())],
      offer: [ok(stateWith())],
    };
    await open();
    await pass(14);
    expect(named('state')).toBe(1);
    await pass(2);
    expect([named('state'), named('offer')]).toEqual([2, 0]);
    await pass(15);
    expect([named('state'), named('offer')]).toEqual([3, 1]);
    expect(screen.getByRole('button', { name: 'Take: Game 1' })).toBeVisible();
    // Nothing more to wait for.
    await pass(100);
    expect([named('state'), named('offer')]).toEqual([3, 1]);
  });

  it('stays when somebody was faster, with the new time', async () => {
    answers = {
      state: [ok(crowded(100)), ok(free()), ok(crowded(150))],
      offer: [ok(crowded(170))],
    };
    await open();
    await pass(15);
    expect(named('offer')).toBe(1);
    expect(screen.getByRole('heading', { name: BUSY })).toBeVisible();
    expect(
      screen.getByText('The next game may be free in 2:50.'),
    ).toBeVisible();
    expect(screen.queryByText(/There are no other games left/)).toBeNull();
    await pass(15);
    expect([named('state'), named('offer')]).toEqual([3, 1]);
  });

  it('does nothing in the background and asks when the member is back', async () => {
    answers = { state: [ok(crowded(30))], offer: [ok(stateWith())] };
    await open();
    await look('hidden');
    await pass(300);
    expect(calls).toEqual(['state']);
    answers.state = [ok(free())];
    await look('visible');
    await pass(1);
    expect(named('offer')).toBe(1);
    expect(screen.getByRole('button', { name: 'Take: Game 1' })).toBeVisible();
  });

  it('never asks more often than every five seconds', async () => {
    answers = { state: [ok(crowded(1))], offer: [ok(crowded(1))] };
    await open();
    await pass(60);
    expect(named('offer')).toBeGreaterThan(3);
    expect(named('offer')).toBeLessThanOrEqual(12);
  });

  it('does not repeat by itself what failed', async () => {
    answers = {
      state: [ok(crowded(5)), [500, null]],
      offer: [[500, null]],
    };
    await open();
    await pass(60);
    expect(named('offer')).toBe(1);
  });

  it('stops when the page is left', async () => {
    answers = { state: [ok(crowded(30))] };
    const page = await open();
    page.unmount();
    await pass(100);
    expect(calls).toEqual(['state']);
  });

  it('answers the button, also when nothing changed', async () => {
    answers = {
      state: [ok(crowded())],
      offer: [ok(crowded(50)), ok(stateWith())],
    };
    await open();
    await press('Check again');
    expect(
      screen.getByText(/^Checked at .*: no free games yet.$/),
    ).toBeVisible();
    expect(
      screen.getByText('The next game may be free in 0:50.'),
    ).toBeVisible();

    await press('Check again');
    await pass(1);
    expect(
      screen.getByRole('heading', { name: 'Choose a game' }),
    ).toHaveFocus();
  });

  it('comes right after "open" when there is nothing free', async () => {
    answers = {
      state: [ok(stateWith({ started: false, offer: [], holdSeconds: null }))],
      offer: [ok(crowded())],
    };
    await open();
    await press('Open my three games');
    await pass(1);
    expect(screen.getByRole('heading', { name: BUSY })).toHaveFocus();
    expect(screen.queryByText(/^Your cards/)).toBeNull();
  });

  it.each([
    ['uk', 1, /^Поверніться за хвилину:/],
    ['uk', 3, /^Поверніться за 2–3 хвилини:/],
    ['uk', 10, /^Поверніться за 5–10 хвилин:/],
    ['en', 1, /^Come back in a minute:/],
    ['fr', 3, /^Revenez dans 2–3 minutes/],
    ['pt', 10, /^Volte em 5–10 minutos:/],
  ])('says in %s when to come back: %i', async (locale, holdMinutes, text) => {
    answers = { state: [ok(crowded())] };
    await open({ locale, giveaway: { holdMinutes } });
    expect(screen.getByText(text)).toBeVisible();
  });
});

describe('when others are choosing from the rest', () => {
  const REST =
    /^Other members are choosing from the rest of the games. You get/;
  const two = (pool) =>
    stateWith({
      offer: cards(1, 2),
      busySeconds: 100,
      noOtherGames: true,
      ...pool,
    });

  it('adds a card when it is free, while the own ones are kept', async () => {
    answers = {
      state: [ok(two()), ok(two({ busySeconds: null, offerStale: true }))],
      offer: [ok(stateWith())],
    };
    await open();
    expect(screen.getByText(REST)).toBeVisible();
    expect(screen.queryByText(/nothing to reroll into/)).toBeNull();
    await pass(15);
    expect(named('offer')).toBe(1);
    expect(screen.getByText('New cards: Game 3.')).toBeVisible();
    expect(screen.queryByText(REST)).toBeNull();
  });

  it('asks for nothing after the own time is over', async () => {
    answers = { state: [ok(two({ holdSeconds: 10 }))] };
    await open();
    await pass(300);
    expect(calls).toEqual(['state']);
    expect(screen.getByText(HOLD_OVER)).toBeVisible();
  });

  it('asks for nothing while the member answers the question', async () => {
    answers = { state: [ok(two())] };
    await open();
    await press('Take: Game 1');
    await pass(60);
    expect(calls).toEqual(['state']);
  });

  it('explains why there is nothing to reroll into, until it may be possible', async () => {
    const text =
      'Other members are choosing from the rest of the games. Try again a little later.';
    const full = stateWith({ busySeconds: 20, noOtherGames: true });
    answers = {
      state: [ok(full)],
      reroll: [[422, { ...full, error: 'others_busy' }]],
    };
    await open();
    expect(screen.getByText(text)).toBeVisible();
    await press('Reroll');
    expect(named('reroll')).toBe(0);

    await pass(20);
    expect(screen.queryByText(text)).toBeNull();
    await press('Reroll');
    expect(named('reroll')).toBe(1);
    // In the answer and under the cards.
    expect(screen.getAllByText(text)).toHaveLength(2);
    expect(named('state')).toBe(1);
  });
});

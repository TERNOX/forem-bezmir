import { h } from 'preact';
import {
  act,
  fireEvent,
  render,
  screen,
  waitFor,
  within,
} from '@testing-library/preact';
import '@testing-library/jest-dom';
import { GiveawayApp } from '../GiveawayApp';
import { request } from '@utilities/http';

jest.mock('@utilities/http', () => ({ request: jest.fn() }));

const plural = (one, other = `${one}s`) => ({ one, other });
const strings = {
  loading: 'Loading',
  retry: 'Try again',
  reload: 'Reload the page',
  sign_in: 'Sign in',
  games: plural('%{count} game'),
  games_to_take: plural('%{count} game'),
  rerolls: plural('%{count} reroll'),
  open_title: 'Three games are waiting',
  open_button: 'Open',
  opening: 'Opening',
  allowance: 'With %{reputation} you can take %{games} and have %{rerolls}.',
  allowance_no_rerolls: 'With %{reputation} you can take %{games}.',
  next_tier: 'From %{reputation}: %{games} and %{rerolls}.',
  choose_title: 'Choose a game',
  choose_more_title: 'Take more',
  choose_hint: 'You can take %{games} more.',
  offer_announcement: 'Your cards: %{games}.',
  take: 'Take',
  taking: 'Taking',
  gone: 'Just taken',
  confirm_title: 'Take “%{title}”?',
  confirm_only: 'Only one game.',
  confirm_more: '%{games} more after this.',
  confirm_last: 'The last one.',
  confirm_final: 'No way back.',
  confirm_yes: 'Yes, take it',
  confirm_no: 'Let me think',
  reroll: 'Reroll',
  rerolls_left: '%{rerolls} left.',
  rerolls_left_today: '%{rerolls} left, %{today} today.',
  rerolls_tomorrow: '%{rerolls} left, tomorrow.',
  rerolls_none: 'No rerolls left.',
  rerolls_renew: 'New rerolls tomorrow.',
  rerolls_zero: 'No rerolls yet.',
  no_other_games: 'No other games.',
  extra_wait: 'The next one from %{date}.',
  nothing_left: 'Nothing left for you.',
  swapped: 'A game is gone. Now: %{games}.',
  sold_out: 'Somebody took “%{title}”, choose another.',
  sold_out_last: 'Somebody took “%{title}”.',
  taken: 'You took “%{title}”.',
  taken_held: '“%{title}” is set aside.',
  status_held: 'Being checked.',
  error_duplicate_suspected: 'This account can not take a game.',
  award_title: 'Your game',
  done: 'That is all.',
  my_games: 'My games',
  show_key: 'Show the key',
  reason_preview: 'An example.',
  reason_low_reputation: 'You need %{required}, you have %{current}.',
  reason_account_too_new: 'Only accounts from before %{date}.',
  reason_upcoming: 'Starts on %{date}.',
  reason_closed: 'It is over.',
  reason_sign_in: 'Sign in to open.',
  error_rate_limited: 'Wait a minute.',
  error_try_again: 'Busy, try again.',
  error_offline: 'No connection.',
  error_session: 'The page is out of date.',
  error_no_rerolls: 'No rerolls right now.',
  error_not_eligible: 'You can not take part now.',
  error_sign_in: 'You are signed out.',
  error_generic: 'Something went wrong.',
  credits: plural('%{count} credit'),
  credits_missing: { other: '%{count} missing.' },
  free_taken: { one: 'The free one is taken.', other: 'The free ones are.' },
  credit_title: 'One more for %{credits}',
  balance: 'You have %{credits}.',
  credit_more: '%{games} more like this.',
  credits_earn: 'Badges give credits.',
  badges_link: 'Badges',
  credits_link: 'My credits',
  extra_wait_short: 'From %{date}.',
  take_paid: 'Take for %{credits}',
  confirm_title_paid: 'Take “%{title}” for %{credits}?',
  confirm_credits: 'You have %{balance}, then %{left}.',
  confirm_last_free: 'The next one costs %{credits}.',
  taken_paid: '“%{title}” for %{credits}, now %{balance}.',
  taken_held_paid: '“%{title}” is set aside for %{credits}.',
  price_changed: 'Now it costs %{credits}.',
  free_used_up: 'No free ones left, but for %{credits}.',
  paid: 'Paid %{credits}.',
  error_not_enough_credits: 'Too few credits.',
};

const giveaway = {
  slug: 'winter',
  url: '/giveaways/winter',
  opensAt: '2026-12-01T18:00:00Z',
  closesAt: null,
  accountCutoffAt: '2026-11-30T22:00:00Z',
  rerollsDaily: false,
};

const card = (itemId, extra) => ({
  itemId,
  title: `Game ${itemId}`,
  imageUrl: null,
  placeholderTone: 1,
  platform: 'steam',
  delivery: 'key',
  available: true,
  ...extra,
});
const award = (itemId) => ({ ...card(itemId), id: 90, status: 'delivered' });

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
    offer: [card(1), card(2), card(3)],
    offerStale: false,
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
const refused = (reason, extra) => ({
  ...stateWith(),
  eligible: false,
  reason,
  pool: null,
  ...extra,
});

// Answers in turn per address: [status, body], a promise of it or an Error; the
// last one stays.
let answers;
let calls;
beforeEach(() => {
  calls = [];
  request.mockReset();
  request.mockImplementation(async (url, { body } = {}) => {
    const name = url.split('/').pop();
    calls.push(body ? [name, body] : [name]);
    const queue = answers[name] || [];
    const answer = queue.length > 1 ? queue.shift() : queue[0];
    if (!answer) throw new Error(`Unexpected request to ${url}`);
    if (answer instanceof Error) throw answer;
    const [status, data] = await answer;
    return { status, ok: status < 400, json: async () => data };
  });
  document.head.innerHTML = '<meta name="csrf-token" content="old">';
});
afterEach(() => jest.useRealTimers());

// An answer that comes when the test says so.
function later() {
  let resolve;
  const promise = new Promise((done) => {
    resolve = done;
  });
  return { promise, resolve };
}

const ok = (state) => [200, state];
const refusal = (error, state) => [422, { ...state, error }];
const named = (name) => calls.filter(([call]) => call === name);

function open(payload) {
  return render(
    <GiveawayApp
      payload={{
        giveaway,
        strings,
        locale: 'en',
        tiers: [{ reputation: 100, rerolls: 5, awards: 2 }],
        preview: null,
        keyInEmail: false,
        myGamesUrl: '/giveaways/mine',
        badgesUrl: '/badges',
        creditsUrl: '/credits',
        ...payload,
      }}
    />,
  );
}

const button = (name) => screen.getByRole('button', { name });
const pick = async (title) => {
  fireEvent.click(
    await screen.findByRole('button', { name: `Take: ${title}` }),
  );
  fireEvent.click(await screen.findByRole('button', { name: 'Yes, take it' }));
};

describe('GiveawayApp', () => {
  it('opens three games, with the limits said before', async () => {
    answers = {
      state: [ok(stateWith({ started: false, offer: [] }))],
      offer: [ok(stateWith())],
    };
    open();
    await screen.findByText('With 10 you can take 1 game and have 2 rerolls.');
    expect(screen.getByText('From 100: 2 games and 5 rerolls.')).toBeVisible();

    fireEvent.click(button('Open'));
    expect(
      await screen.findByText('Your cards: Game 1, Game 2, Game 3.'),
    ).toBeInTheDocument();
    expect(screen.getAllByRole('listitem')).toHaveLength(3);
    await waitFor(() =>
      expect(
        screen.getByRole('heading', { name: 'Choose a game' }),
      ).toHaveFocus(),
    );
  });

  it('takes a game only after a confirmation and moves the focus to it', async () => {
    answers = {
      state: [ok(stateWith())],
      claim: [
        ok(stateWith({ offer: [], awardsUsed: 1 }, { awards: [award(2)] })),
      ],
    };
    open();
    fireEvent.click(
      await screen.findByRole('button', { name: 'Take: Game 2' }),
    );
    const dialog = await screen.findByRole('dialog');
    expect(dialog).toHaveTextContent('Only one game. No way back.');
    expect(
      within(dialog).getByRole('heading', { name: 'Take “Game 2”?' }),
    ).toHaveFocus();
    expect(named('claim')).toHaveLength(0);

    fireEvent.click(
      within(dialog).getByRole('button', { name: 'Let me think' }),
    );
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
    expect(named('claim')).toHaveLength(0);

    await pick('Game 2');
    expect(await screen.findByText('You took “Game 2”.')).toBeInTheDocument();
    expect(named('claim')).toEqual([['claim', { item_id: 2 }]]);
    expect(screen.queryByRole('dialog')).toBeNull();
    expect(screen.queryByText('Choose a game')).toBeNull();
    expect(button('Show the key: Game 2')).toBeVisible();
    expect(screen.getByRole('link', { name: 'My games' })).toHaveAttribute(
      'data-no-instant',
    );
    await waitFor(() =>
      expect(screen.getByRole('heading', { name: 'Your game' })).toHaveFocus(),
    );
  });

  it('says that a held game has to be checked first', async () => {
    const held = { ...award(2), status: 'held' };
    answers = {
      state: [ok(stateWith())],
      claim: [ok(stateWith({ offer: [], awardsUsed: 1 }, { awards: [held] }))],
    };
    open({ keyInEmail: true });
    await pick('Game 2');
    expect(await screen.findByText('“Game 2” is set aside.')).toBeVisible();
    expect(screen.getByText('Being checked.')).toBeVisible();
    expect(screen.queryByText('You took “Game 2”.')).toBeNull();
    expect(screen.queryByRole('button', { name: /Show the key/ })).toBeNull();
  });

  it('says plainly when the account can not take a game', async () => {
    answers = {
      state: [ok(stateWith())],
      claim: [refusal('duplicate_suspected', stateWith())],
    };
    open();
    await pick('Game 1');
    expect(
      await screen.findByText('This account can not take a game.'),
    ).toBeVisible();
    expect(screen.getAllByRole('listitem')).toHaveLength(3);
  });

  it('keeps the dialog open while the game is being taken', async () => {
    const claim = later();
    answers = { state: [ok(stateWith())], claim: [claim.promise] };
    open();
    await pick('Game 2');
    const taking = await screen.findByRole('button', { name: 'Taking' });
    expect(taking).toHaveAttribute('aria-disabled', 'true');

    fireEvent.click(button('Let me think'));
    fireEvent.click(screen.getByTestId('modal-overlay'));
    fireEvent.keyDown(window, { code: 'Escape', key: 'Escape' });
    await act(async () => {});
    expect(screen.getByRole('dialog')).toContainElement(taking);

    claim.resolve(
      ok(stateWith({ offer: [], awardsUsed: 1 }, { awards: [award(2)] })),
    );
    await screen.findByText('You took “Game 2”.');
    expect(screen.queryByRole('dialog')).toBeNull();
  });

  it('ignores a reload that was asked while the game was being taken', async () => {
    jest.spyOn(Math, 'random').mockReturnValue(0);
    const claim = later();
    const reload = later();
    answers = {
      state: [ok(stateWith()), reload.promise],
      claim: [claim.promise],
    };
    // The page asks for the state again a second after the giveaway closes.
    const closesAt = new Date(Date.now() + 500).toISOString();
    open({ giveaway: { ...giveaway, closesAt } });
    await pick('Game 2');
    await waitFor(() => expect(named('state')).toHaveLength(2), {
      timeout: 4000,
    });

    claim.resolve(
      ok(stateWith({ offer: [], awardsUsed: 1 }, { awards: [award(2)] })),
    );
    await screen.findByText('You took “Game 2”.');
    await act(async () => {
      reload.resolve(ok(stateWith()));
      // Long enough for the answer to reach the page.
      await new Promise((resolve) => setTimeout(resolve, 50));
    });
    expect(button('Show the key: Game 2')).toBeVisible();
    expect(screen.queryByText('Choose a game')).toBeNull();
    Math.random.mockRestore();
  });

  it('sends one request for a double click', async () => {
    answers = {
      state: [ok(stateWith())],
      reroll: [ok(stateWith({ rerollsUsed: 1 }))],
    };
    open();
    const reroll = await screen.findByRole('button', { name: 'Reroll' });
    fireEvent.click(reroll);
    fireEvent.click(reroll);
    await waitFor(() =>
      expect(reroll).toHaveAttribute('aria-disabled', 'false'),
    );
    expect(named('reroll')).toEqual([['reroll', { rerolls_used: 0 }]]);
  });

  it.each([
    [{}, '2 rerolls left.', false],
    [{ rerollsLeft: 1, rerollsLeftToday: 1 }, '1 reroll left.', false],
    [
      { rerollsLeft: 4, rerollsLeftToday: 1 },
      '4 rerolls left, 1 today.',
      false,
    ],
    [
      { rerollsLeft: 4, rerollsLeftToday: 0 },
      '4 rerolls left, tomorrow.',
      true,
    ],
    [{ rerollsLeft: 0, rerollsLeftToday: 0 }, 'No rerolls left.', true],
    [
      { rerollsLeft: 0, rerollsLeftToday: 0, rerollsAllowance: 0 },
      'No rerolls yet.',
      true,
    ],
    [{ noOtherGames: true }, 'No other games.', true],
  ])('says how many rerolls there are: %j', async (pool, text, disabled) => {
    answers = { state: [ok(stateWith(pool))] };
    open();
    expect(await screen.findByText(text)).toBeInTheDocument();
    const reroll = button('Reroll');
    expect(reroll).toHaveAttribute('aria-disabled', String(disabled));
    if (disabled) fireEvent.click(reroll);
    expect(named('reroll')).toHaveLength(0);
  });

  it('shows new cards when somebody else takes the game first', async () => {
    const after = stateWith({ offer: [card(1), card(3), card(4)] });
    answers = { state: [ok(stateWith())], claim: [refusal('sold_out', after)] };
    open();
    await pick('Game 2');
    expect(
      await screen.findByText('Somebody took “Game 2”, choose another.'),
    ).toBeInTheDocument();
    expect(screen.queryByRole('dialog')).toBeNull();
    expect(screen.queryByText('Game 2')).toBeNull();
    expect(button('Take: Game 4')).toBeVisible();
  });

  it('replaces a dead card once, for free', async () => {
    const dead = stateWith({
      offer: [card(1), card(2, { available: false }), card(3)],
      offerStale: true,
    });
    answers = {
      state: [ok(dead)],
      offer: [ok(stateWith({ offer: [card(1), card(4), card(3)] }))],
    };
    open();
    expect(
      await screen.findByText('A game is gone. Now: Game 1, Game 4, Game 3.'),
    ).toBeInTheDocument();
    expect(named('offer')).toHaveLength(1);
  });

  it('does not repeat a failed replacement by itself, but offers to', async () => {
    const dead = stateWith({
      offer: [card(1), card(2, { available: false })],
      offerStale: true,
    });
    answers = {
      state: [ok(dead)],
      offer: [
        [429, { error: 'rate_limited' }],
        ok(stateWith({ offer: [card(1), card(4), card(3)] })),
      ],
    };
    open();
    expect(await screen.findByText('Wait a minute.')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Take: Game 2' })).toBeNull();
    expect(named('offer')).toHaveLength(1);
    fireEvent.click(button('Try again'));
    expect(await screen.findByText(/^A game is gone/)).toBeInTheDocument();
  });

  it('lets people look but not take before the second slot opens', async () => {
    answers = {
      state: [
        ok(
          stateWith(
            {
              awardsUsed: 1,
              awardsAllowed: 2,
              extraOpensAt: '2999-01-01T18:00:00Z',
            },
            { awards: [award(9)] },
          ),
        ),
      ],
    };
    open();
    // 20:00 in Kyiv, wherever the visitor is.
    expect(
      await screen.findByText(/^The next one from January 1.*20:00/),
    ).toBeVisible();
    fireEvent.click(button('Take: Game 1'));
    expect(screen.queryByRole('dialog')).toBeNull();
  });

  it.each([
    ['low_reputation', 'You need 5, you have 10.'],
    ['account_too_new', /^Only accounts from before December 1/],
    ['upcoming', /^Starts on December 1.*20:00/],
    ['closed', 'It is over.'],
  ])('explains %s without a button', async (reason, text) => {
    answers = { state: [ok(refused(reason))] };
    open();
    expect(await screen.findByText(text)).toBeInTheDocument();
    expect(screen.queryByRole('button')).toBeNull();
  });

  describe('games for credits', () => {
    const selling = (credit, pool, extra) =>
      stateWith(
        {
          awardsUsed: 1,
          credit: { cost: 250, balance: 300, left: 1, ...credit },
          ...pool,
        },
        { awards: [award(9)], ...extra },
      );
    const buy = async (title = 'Game 2', price = '250 credits') => {
      fireEvent.click(
        await screen.findByRole('button', {
          name: `Take for ${price}: ${title}`,
        }),
      );
      return screen.findByRole('dialog');
    };

    it('says the price and the balance, asks, pays and shows what is left', async () => {
      const paid = { ...award(2), id: 91, paidCredits: 250 };
      answers = {
        state: [ok(selling())],
        claim: [
          ok(
            selling(
              { balance: 50, left: 0 },
              { offer: [] },
              { awards: [award(9), paid] },
            ),
          ),
        ],
      };
      open();
      expect(
        await screen.findByRole('heading', {
          name: 'One more for 250 credits',
        }),
      ).toBeInTheDocument();
      expect(
        screen.getByText('The free one is taken. You have 300 credits.'),
      ).toBeInTheDocument();
      expect(screen.queryByText(/That is all/)).toBeNull();

      const dialog = await buy();
      expect(dialog).toHaveTextContent('Take “Game 2” for 250 credits?');
      expect(dialog).toHaveTextContent(
        'You have 300 credits, then 50 credits.',
      );
      expect(named('claim')).toHaveLength(0);
      fireEvent.click(
        within(dialog).getByRole('button', { name: 'Take for 250 credits' }),
      );
      expect(
        await screen.findByText('“Game 2” for 250 credits, now 50 credits.'),
      ).toBeInTheDocument();
      expect(named('claim')).toEqual([
        ['claim', { item_id: 2, pay_with_credits: true, expected_cost: 250 }],
      ]);
      expect(screen.getByText('Paid 250 credits.')).toBeInTheDocument();
      expect(screen.getByText(/That is all/)).toBeInTheDocument();
    });

    it('never offers to pay while a free game is left, but says that the next one costs', async () => {
      answers = {
        state: [
          ok(stateWith({ credit: { cost: 250, balance: 300, left: 1 } })),
        ],
        claim: [ok(selling())],
      };
      open();
      fireEvent.click(
        await screen.findByRole('button', { name: 'Take: Game 1' }),
      );
      expect(await screen.findByRole('dialog')).toHaveTextContent(
        'The next one costs 250 credits.',
      );
      fireEvent.click(button('Yes, take it'));
      await waitFor(() => expect(named('claim')).toHaveLength(1));
      expect(named('claim')[0][1]).toEqual({ item_id: 1 });
      await screen.findByText('One more for 250 credits');
    });

    it('says how many credits are missing and shows no cards', async () => {
      answers = {
        state: [ok(selling({ balance: 180 }, { offerStale: true }))],
      };
      open();
      expect(await screen.findByText('70 missing.')).toBeInTheDocument();
      expect(screen.getByRole('link', { name: 'Badges' })).toHaveAttribute(
        'href',
        '/badges',
      );
      expect(screen.getByRole('link', { name: 'My credits' })).toHaveAttribute(
        'href',
        '/credits',
      );
      expect(screen.queryByText('Game 1')).toBeNull();
      expect(screen.queryByRole('button', { name: 'Reroll' })).toBeNull();
      expect(named('offer')).toHaveLength(0);
    });

    it('pays the price that was in the question, and says when it is another one', async () => {
      answers = {
        state: [ok(selling())],
        claim: [
          [409, { ...selling({ cost: 280 }), error: 'price_changed' }],
          refusal('not_enough_credits', selling({ cost: 280, balance: 10 })),
        ],
      };
      open();
      await buy();
      fireEvent.click(button('Take for 250 credits'));
      expect(
        await screen.findByText('Now it costs 280 credits.'),
      ).toBeInTheDocument();

      await buy('Game 2', '280 credits');
      fireEvent.click(button('Take for 280 credits'));
      expect(await screen.findByText('Too few credits.')).toBeInTheDocument();
      expect(screen.getByText('270 missing.')).toBeInTheDocument();
      expect(named('claim').map(([, body]) => body.expected_cost)).toEqual([
        250, 280,
      ]);
    });

    it('explains when the free game was taken in another tab', async () => {
      answers = {
        state: [
          ok(stateWith({ credit: { cost: 250, balance: 300, left: 1 } })),
        ],
        claim: [refusal('limit_reached', selling())],
      };
      open();
      await pick('Game 1');
      expect(
        await screen.findByText('No free ones left, but for 250 credits.'),
      ).toBeInTheDocument();
    });

    it('says that a held game is paid for', async () => {
      const held = {
        ...award(2),
        id: 91,
        status: 'held',
        paidCredits: 250,
      };
      answers = {
        state: [ok(selling())],
        claim: [
          ok(
            selling({ balance: 50, left: 0 }, {}, { awards: [award(9), held] }),
          ),
        ],
      };
      open();
      await buy();
      fireEvent.click(button('Take for 250 credits'));
      expect(
        await screen.findByText('“Game 2” is set aside for 250 credits.'),
      ).toBeInTheDocument();
    });

    it('says when it starts, and how many can be bought', async () => {
      answers = { state: [ok(selling({ left: 2 }))] };
      const page = open();
      expect(
        await screen.findByText(/2 games more like this/),
      ).toBeInTheDocument();
      page.unmount();

      answers = {
        state: [ok(selling({}, { extraOpensAt: '2026-12-02T18:00:00Z' }))],
      };
      open();
      expect(
        await screen.findByRole('button', {
          name: 'Take for 250 credits: Game 1',
        }),
      ).toHaveAttribute('aria-disabled', 'true');
      expect(screen.getByText(/The next one from/)).toBeInTheDocument();
    });
  });

  it('asks visitors to sign in', async () => {
    window.showLoginModal = jest.fn();
    answers = { state: [ok(refused('sign_in', { signedIn: false }))] };
    open();
    fireEvent.click(await screen.findByRole('button', { name: 'Sign in' }));
    expect(window.showLoginModal).toHaveBeenCalled();
    delete window.showLoginModal;
  });

  it('shows managers examples that can not be taken', async () => {
    answers = { state: [ok(refused('draft'))] };
    open({ preview: [card(1), card(2)] });
    expect(await screen.findByText('An example.')).toBeInTheDocument();
    expect(screen.getAllByRole('listitem')).toHaveLength(2);
    expect(screen.queryByRole('button')).toBeNull();
  });

  describe('when an answer is not the expected one', () => {
    const cases = [
      ['too many requests', [429, { error: 'rate_limited' }], 'Wait a minute.'],
      ['a page of the site', [500, null], 'Something went wrong.'],
      ['no connection', new TypeError('Failed to fetch'), 'No connection.'],
      [
        'a refusal',
        refusal('no_rerolls', stateWith()),
        'No rerolls right now.',
      ],
    ];
    it.each(cases)(
      'says so and works again after %s',
      async (_, answer, text) => {
        answers = {
          state: [ok(stateWith())],
          reroll: [answer, ok(stateWith({ offer: [card(7)], rerollsUsed: 1 }))],
        };
        open();
        fireEvent.click(await screen.findByRole('button', { name: 'Reroll' }));
        expect(await screen.findByText(text)).toBeInTheDocument();
        expect(button('Take: Game 1')).toHaveAttribute(
          'aria-disabled',
          'false',
        );

        fireEvent.click(button('Reroll'));
        expect(
          await screen.findByRole('button', { name: 'Take: Game 7' }),
        ).toBeVisible();
        expect(screen.queryByText(text)).toBeNull();
      },
    );

    it('believes the state, not the error, when the answer to a pick got lost', async () => {
      const taken = stateWith(
        { offer: [], awardsUsed: 1 },
        { awards: [award(2)] },
      );
      answers = {
        state: [ok(stateWith()), ok(taken)],
        claim: [new TypeError('Failed to fetch')],
      };
      open();
      await pick('Game 2');
      expect(await screen.findByText('You took “Game 2”.')).toBeInTheDocument();
      expect(screen.queryByText('No connection.')).toBeNull();
    });

    it('gets a new CSRF token and repeats the request', async () => {
      answers = {
        state: [ok(stateWith())],
        base_data: [[200, { token: 'new' }]],
        claim: [
          [422, { error: 'Your session has expired.' }],
          ok(stateWith({ offer: [], awardsUsed: 1 }, { awards: [award(2)] })),
        ],
      };
      open();
      await pick('Game 2');
      expect(await screen.findByText('You took “Game 2”.')).toBeInTheDocument();
      expect(document.querySelector('meta[name="csrf-token"]').content).toBe(
        'new',
      );
    });

    it('offers to reload when a new token does not help', async () => {
      answers = {
        state: [ok(stateWith())],
        base_data: [[200, { token: 'new' }]],
        reroll: [[422, { error: 'Your session has expired.' }]],
      };
      open();
      fireEvent.click(await screen.findByRole('button', { name: 'Reroll' }));
      expect(
        await screen.findByText('The page is out of date.'),
      ).toBeInTheDocument();
      expect(button('Reload the page')).toBeVisible();
      expect(named('reroll')).toHaveLength(2);
    });

    it('repeats the request once when the server was busy', async () => {
      jest.useFakeTimers();
      answers = {
        state: [ok(stateWith())],
        reroll: [
          [503, { error: 'try_again' }],
          ok(stateWith({ offer: [card(8)], rerollsUsed: 1 })),
        ],
      };
      open();
      fireEvent.click(await screen.findByRole('button', { name: 'Reroll' }));
      await act(async () => {
        // The answer comes first, then the pause before the second try.
        for (let i = 0; i < 10; i += 1) await Promise.resolve();
        jest.advanceTimersByTime(2100);
        for (let i = 0; i < 10; i += 1) await Promise.resolve();
      });
      expect(button('Take: Game 8')).toBeInTheDocument();
      expect(screen.queryByText('Busy, try again.')).toBeNull();
    });

    it('asks to sign in again after signing out in another tab', async () => {
      const signedOut = refused('sign_in', { signedIn: false });
      answers = {
        state: [ok(stateWith())],
        claim: [[401, { ...signedOut, error: 'sign_in' }]],
      };
      open();
      await pick('Game 1');
      expect(
        await screen.findByText('You are signed out.'),
      ).toBeInTheDocument();
      expect(screen.queryByRole('dialog')).toBeNull();
      expect(button('Sign in')).toBeVisible();
    });

    it('can be loaded again when the first load fails', async () => {
      answers = { state: [new TypeError('Failed to fetch'), ok(stateWith())] };
      open();
      fireEvent.click(await screen.findByRole('button', { name: 'Try again' }));
      expect(await screen.findByText('Choose a game')).toBeInTheDocument();
    });
  });
});

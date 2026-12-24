import { h } from 'preact';
import { fireEvent, render, screen } from '@testing-library/preact';
import '@testing-library/jest-dom';
import { RaffleApp } from '../RaffleApp';
import { request } from '@utilities/http';

jest.mock('@utilities/http', () => ({ request: jest.fn() }));

const strings = {
  loading: 'Loading',
  retry: 'Try again',
  sign_in: 'Sign in',
  my_games: 'My games',
  show_key: 'Show the key',
  key_email: 'Also by email.',
  status_held: 'Being checked.',
  raffle_invitation: 'Enter the raffle',
  raffle_enter: 'Enter',
  raffle_entering: 'Entering',
  raffle_you_are_in: 'You are in',
  raffle_entered_notice: 'Done.',
  raffle_left_notice: 'You left.',
  raffle_leave: 'Leave',
  raffle_leaving: 'Leaving',
  raffle_not_now: 'Only if this changes.',
  raffle_entrants: 'Entrants: %{count}.',
  raffle_drawing: 'Drawing',
  raffle_drawing_text: 'A few minutes.',
  raffle_won: 'You won!',
  raffle_prize: 'Your prize',
  raffle_open_again: 'Not twice.',
  raffle_taken_back: 'Your prize was cancelled',
  raffle_lost: 'No luck this time',
  raffle_lost_text: 'Come again.',
  raffle_over: 'The winners are drawn',
  raffle_winners: 'Winners',
  winners_public: 'Everyone can see this.',
  raffle_winners_more: 'And %{count} more.',
  raffle_preview: 'Members enter here',
  raffle_reason_upcoming: 'Enter from %{date}.',
  raffle_reason_sign_in: 'Sign in to enter.',
  raffle_reason_cancelled: 'This raffle was cancelled.',
  reason_sign_in: 'Sign in to open three games.',
  reason_low_reputation: 'You need %{required}, you have %{current}.',
  error_already_won: 'You had a prize.',
  error_rate_limited: 'Wait a minute.',
  error_generic: 'Something went wrong.',
};

const NOW = new Date('2026-12-20T10:00:00Z');
const giveaway = {
  slug: 'draw',
  kind: 'raffle',
  url: '/giveaways/draw',
  opensAt: null,
  closesAt: '2026-12-24T18:00:00Z',
  accountCutoffAt: null,
};
const stateWith = (raffle, extra) => ({
  signedIn: true,
  eligible: true,
  reason: null,
  reputation: 12,
  minReputation: 10,
  phase: 'open',
  pool: null,
  awards: [],
  raffle: {
    entered: false,
    entrantsCount: 7,
    opensAt: null,
    closesAt: giveaway.closesAt,
    result: null,
    winners: [],
    winnersMore: 0,
    ...raffle,
  },
  ...extra,
});
const refused = (reason, raffle, extra) =>
  stateWith(raffle, { eligible: false, reason, ...extra });
const drawn = (raffle, extra) =>
  refused('closed', raffle, { phase: 'drawn', ...extra });
const award = {
  id: 90,
  itemId: 1,
  title: 'Hades',
  imageUrl: null,
  placeholderTone: 1,
  platform: 'steam',
  delivery: 'key',
  status: 'delivered',
};

const respond = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => null },
  json: () => Promise.resolve(body),
});
const answers = (...list) =>
  list.forEach((answer) => request.mockResolvedValueOnce(respond(answer)));
const open = (payload = {}) =>
  render(
    <RaffleApp
      payload={{
        giveaway,
        tiers: [],
        preview: null,
        myGamesUrl: '/giveaways/mine',
        keyInEmail: true,
        locale: 'en',
        strings,
        ...payload,
      }}
    />,
  );
// Time passes, and the answers of the server arrive. Not with findBy*: it works
// inside act, and then Preact forgets the effects that set the next timer.
const pass = async (time) => {
  jest.advanceTimersByTime(time);
  for (let i = 0; i < 20; i += 1) await Promise.resolve();
};
const calls = () =>
  request.mock.calls.map(([url, options]) => [url, options?.method || 'GET']);

describe('<RaffleApp />', () => {
  beforeEach(() => {
    request.mockReset();
    jest.useFakeTimers('modern');
    jest.setSystemTime(NOW);
    jest.spyOn(Math, 'random').mockReturnValue(0);
  });
  afterEach(() => {
    jest.restoreAllMocks();
    jest.useRealTimers();
  });

  it('enters, and a double click does not leave again', async () => {
    answers(stateWith(), stateWith({ entered: true, entrantsCount: 8 }));
    open();
    await pass(0);
    const button = screen.getByRole('button', { name: 'Enter' });
    fireEvent.click(button);
    fireEvent.click(button);
    await pass(0);
    const title = screen.getByRole('heading', { name: 'You are in' });
    expect(screen.getByText('Entrants: 8.')).toBeInTheDocument();
    expect(screen.getByText('Done.')).toBeInTheDocument();
    await pass(100);
    expect(title).toHaveFocus();
    fireEvent.click(screen.getByRole('button', { name: 'Leave' }));
    expect(calls()).toEqual([
      ['/giveaways/draw/state', 'GET'],
      ['/giveaways/draw/entry', 'POST'],
    ]);

    jest.setSystemTime(NOW.getTime() + 5000);
    answers(stateWith());
    fireEvent.click(screen.getByRole('button', { name: 'Leave' }));
    expect(await screen.findByText('You left.')).toBeInTheDocument();
    expect(calls()[2]).toEqual(['/giveaways/draw/entry', 'DELETE']);
    expect(screen.getByRole('button', { name: 'Enter' })).toBeInTheDocument();
  });

  it('follows the server in the line under the title of the page', async () => {
    const hero = document.createElement('ul');
    hero.id = 'giveaway-facts';
    hero.innerHTML = '<li>Draw on December 24, 20:00</li><li>3 prizes</li>';
    document.body.append(hero);
    const texts = () => [...hero.children].map((item) => item.textContent);
    const [first] = hero.children;

    const facts = ['Draw on December 24, 20:00', '3 prizes'];
    answers(
      stateWith({}, { facts }),
      stateWith({ entered: true }, { facts: ['Draw on <b>', '3 prizes'] }),
    );
    open();
    await pass(0);
    expect(hero.children[0]).toBe(first);
    fireEvent.click(screen.getByRole('button', { name: 'Enter' }));
    await pass(0);
    expect(texts()).toEqual(['Draw on <b>', '3 prizes']);
    hero.remove();
  });

  it('says why entering was refused', async () => {
    answers(stateWith());
    request.mockResolvedValueOnce(
      respond({ error: 'already_won', ...stateWith() }, 422),
    );
    open();
    fireEvent.click(await screen.findByRole('button', { name: 'Enter' }));
    expect(await screen.findByText('You had a prize.')).toBeInTheDocument();
  });

  it('offers a visitor to sign in, with the words of a raffle', async () => {
    answers(refused('sign_in', {}, { signedIn: false }));
    open();
    expect(await screen.findByText('Sign in to enter.')).toBeInTheDocument();
    window.showLoginModal = jest.fn();
    fireEvent.click(screen.getByRole('button', { name: 'Sign in' }));
    expect(window.showLoginModal).toHaveBeenCalled();
  });

  it('lets an entrant leave who could not win now, and says why', async () => {
    answers(refused('low_reputation', { entered: true }));
    open();
    await screen.findByText('You are in');
    expect(screen.getByText('You need 10, you have 12.')).toBeInTheDocument();
    expect(screen.getByText('Only if this changes.')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Leave' })).toBeInTheDocument();
  });

  it('shows when it opens, and that it was cancelled', async () => {
    const opensAt = '2026-12-21T18:00:00Z';
    answers(refused('upcoming', { opensAt }, { phase: 'upcoming' }));
    const first = open();
    await screen.findByText('Enter from December 21 at 20:00.');
    expect(screen.queryByRole('button')).toBeNull();
    first.unmount();

    answers(refused('cancelled', {}, { phase: 'cancelled' }));
    open();
    await screen.findByText('This raffle was cancelled.');
  });

  it('waits for the draw without pressing the server, and shows the prize', async () => {
    const drawing = refused('closed', { entered: true }, { phase: 'drawing' });
    answers(stateWith({ entered: true }), drawing);
    jest.setSystemTime(Date.parse(giveaway.closesAt) - 1000);
    open();
    await pass(0);
    screen.getByText('You are in');
    await pass(3000);
    screen.getByText('Drawing');

    answers(drawing);
    await pass(28000);
    expect(request).toHaveBeenCalledTimes(2);
    await pass(3000);
    expect(request).toHaveBeenCalledTimes(3);

    // Not while the tab is in the background.
    const visibility = jest
      .spyOn(document, 'visibilityState', 'get')
      .mockReturnValue('hidden');
    await pass(33000);
    expect(request).toHaveBeenCalledTimes(3);
    visibility.mockReturnValue('visible');

    answers(
      drawn(
        {
          entered: true,
          result: 'won',
          winners: [{ username: 'olenka', path: '/olenka', title: 'Hades' }],
        },
        { awards: [award] },
      ),
    );
    await pass(33000);
    expect(
      screen.getByRole('heading', { name: 'You won!' }),
    ).toBeInTheDocument();
    await pass(100);
    expect(screen.getAllByRole('status')[0]).toHaveTextContent('You won!');
    expect(
      screen.getByRole('button', { name: /Show the key/ }),
    ).toBeInTheDocument();
    expect(screen.getByRole('link', { name: '@olenka' })).toHaveAttribute(
      'href',
      '/olenka',
    );
    await pass(600000);
    expect(request).toHaveBeenCalledTimes(4);
  });

  it('asks less and less often when the draw does not come', async () => {
    request.mockResolvedValue(
      respond(refused('closed', {}, { phase: 'drawing' })),
    );
    open();
    await pass(0);
    screen.getByText('Drawing');
    const minutes = async (count) => {
      for (let i = 0; i < count * 6; i += 1) await pass(10000);
    };
    await minutes(11);
    const quick = request.mock.calls.length;
    expect(quick).toBeGreaterThan(15);
    expect(quick).toBeLessThanOrEqual(23);
    await minutes(20);
    expect(request.mock.calls.length - quick).toBeLessThanOrEqual(5);
  });

  it('is kind to those who did not win, and neutral to others', async () => {
    const winners = [{ username: 'olenka', path: '/olenka', title: 'Hades' }];
    answers(drawn({ entered: true, result: 'lost', winners, winnersMore: 12 }));
    const first = open();
    await screen.findByText('No luck this time');
    expect(screen.getByText('And 12 more.')).toBeInTheDocument();
    expect(screen.getByText('Everyone can see this.')).toBeInTheDocument();
    first.unmount();

    answers(drawn({ winners: [] }));
    open();
    await screen.findByText('The winners are drawn');
    expect(screen.queryByText('Winners')).toBeNull();
  });

  it('shows a prize without a draw, a held one and one that was taken back', async () => {
    answers(stateWith({ result: 'given' }, { awards: [award] }));
    const first = open();
    await screen.findByRole('heading', { name: 'Your prize' });
    expect(screen.getByText(/Not twice/)).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Enter' })).toBeNull();
    first.unmount();

    answers(
      drawn({ result: 'won' }, { awards: [{ ...award, status: 'held' }] }),
    );
    const second = open();
    await screen.findByText('Being checked.');
    expect(screen.queryByText(/Also by email/)).toBeNull();
    second.unmount();

    answers(drawn({ entered: true, result: 'taken_back' }));
    open();
    await screen.findByText('Your prize was cancelled');
    expect(screen.getByRole('link', { name: 'My games' })).toHaveAttribute(
      'href',
      '/giveaways/mine',
    );
  });

  it('is only an example before the raffle is published', async () => {
    answers(refused('draft', {}, { phase: 'draft' }));
    open({ preview: [] });
    await screen.findByText('Members enter here');
    expect(screen.queryByRole('button')).toBeNull();
  });
});

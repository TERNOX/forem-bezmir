import { h } from 'preact';
import {
  act,
  render,
  screen,
  fireEvent,
  waitFor,
  within,
} from '@testing-library/preact';
import '@testing-library/jest-dom';
import { VotingApp } from '../VotingApp';
import { request } from '@utilities/http';

jest.mock('@utilities/http', () => ({ request: jest.fn() }));

const category = {
  id: 1,
  title: 'Game of the Year',
  maxChoices: 1,
  ranked: false,
  required: false,
  allowOther: false,
  points: [],
  nominees: [{ id: 10, title: 'Clair', imageUrl: null }],
};

const results = {
  ballotsCount: 3,
  categories: { 1: { rows: [{ nomineeId: 10, title: 'Clair', points: 3 }] } },
};

function renderApp(status, publishedResults) {
  return render(
    <VotingApp
      voting={{ slug: 'goty', status, ballotUrl: '/vote/goty/ballot' }}
      categories={[category]}
      results={publishedResults}
      strings={{}}
      signInUrl="/enter"
    />,
  );
}

describe('VotingApp results access', () => {
  beforeEach(() => {
    request.mockResolvedValue({
      json: () =>
        Promise.resolve({ signedIn: false, eligible: false, ballot: null }),
    });
  });

  it('lets people open published results while voting is still open', async () => {
    renderApp('open', results);
    await waitFor(() => expect(request).toHaveBeenCalled());

    fireEvent.click(screen.getByRole('button', { name: 'show_results' }));
    expect(screen.getByText('results_title')).toBeInTheDocument();

    fireEvent.click(screen.getByRole('button', { name: 'back_to_voting' }));
    expect(screen.queryByText('results_title')).not.toBeInTheDocument();
  });

  it('opens on the results once a closed voting has them', async () => {
    renderApp('closed', results);
    await waitFor(() => expect(request).toHaveBeenCalled());

    expect(screen.getByText('results_title')).toBeInTheDocument();
  });

  it('offers no results button until they are published', async () => {
    renderApp('open', null);
    await waitFor(() => expect(request).toHaveBeenCalled());

    expect(
      screen.queryByRole('button', { name: 'show_results' }),
    ).not.toBeInTheDocument();
  });
});

describe('VotingApp results places', () => {
  const ranked = {
    ...category,
    id: 2,
    title: 'Best story',
    maxChoices: 3,
    ranked: true,
    points: [3, 2, 1],
    nominees: [
      { id: 20, title: 'Hades', imageUrl: null },
      { id: 21, title: 'Clair', imageUrl: null },
      { id: 22, title: 'Silksong', imageUrl: null },
      { id: 23, title: 'Nobody picked me', imageUrl: null },
    ],
  };
  const plain = {
    ...category,
    nominees: [
      { id: 10, title: 'Doom', imageUrl: null },
      { id: 11, title: 'Tetris', imageUrl: null },
    ],
  };
  const placesResults = {
    ballotsCount: 2,
    categories: {
      1: {
        voters: 2,
        rows: [
          {
            nomineeId: 10,
            place: 1,
            points: 1,
            votes: 1,
            firsts: 0,
            share: 100,
          },
          {
            nomineeId: 11,
            place: 1,
            points: 1,
            votes: 1,
            firsts: 0,
            share: 100,
          },
        ],
      },
      2: {
        voters: 2,
        rows: [
          {
            nomineeId: 20,
            place: 1,
            points: 4,
            votes: 2,
            firsts: 1,
            share: 100,
          },
          {
            nomineeId: 21,
            place: 1,
            points: 4,
            votes: 2,
            firsts: 1,
            share: 100,
          },
          {
            nomineeId: 22,
            place: 3,
            points: 4,
            votes: 2,
            firsts: 0,
            share: 100,
          },
          {
            nomineeId: 23,
            place: null,
            points: 0,
            votes: 0,
            firsts: 0,
            share: 0,
          },
        ],
      },
    },
  };

  function renderResults() {
    return render(
      <VotingApp
        voting={{
          slug: 'goty',
          status: 'closed',
          ballotUrl: '/vote/goty/ballot',
        }}
        categories={[plain, ranked]}
        results={placesResults}
        strings={{
          points: 'Points: %{count}',
          votes: 'Votes: %{count}',
          first_places: '1st places: %{count}',
          ranked_tie_hint: 'More first places win a points tie.',
        }}
        signInUrl="/enter"
      />,
    );
  }

  function placeOf(title) {
    const row = screen.getByText(title).closest('.voting-results__row');
    return row.querySelector('.voting-results__place').textContent;
  }

  beforeEach(() => {
    request.mockResolvedValue({
      json: () =>
        Promise.resolve({ signedIn: false, eligible: false, ballot: null }),
    });
  });

  it('gives the trophy to every row in first place and to no one else', async () => {
    renderResults();
    await waitFor(() => expect(request).toHaveBeenCalled());

    expect(placeOf('Hades')).toBe('🏆');
    expect(placeOf('Clair')).toBe('🏆');
    expect(placeOf('Silksong')).toBe('3');
    expect(placeOf('Nobody picked me')).toBe('—');
    expect(placeOf('Doom')).toBe('🏆');
    expect(placeOf('Tetris')).toBe('🏆');
    expect(
      screen
        .getByText('Silksong')
        .closest('.voting-results__row')
        .classList.contains('voting-results__row--winner'),
    ).toBe(false);
  });

  it('shows first places and the tie hint only for ranked nominations', async () => {
    const { container } = renderResults();
    await waitFor(() => expect(request).toHaveBeenCalled());

    const sections = container.querySelectorAll('.voting-results__category');
    const [plainSection, rankedSection] = sections;
    expect(plainSection.textContent).not.toContain('1st places');
    expect(plainSection.textContent).not.toContain('More first places');
    const firstsOf = (title) =>
      screen
        .getByText(title)
        .closest('.voting-results__row')
        .querySelector('.voting-results__firsts').textContent;
    expect(firstsOf('Hades')).toBe('1st places: 1');
    expect(firstsOf('Silksong')).toBe('1st places: 0');
    expect(rankedSection.textContent).toContain(
      'More first places win a points tie.',
    );
  });
});

describe('VotingApp results list of nominations', () => {
  const categories = [
    { ...category, id: 7, title: 'Best story' },
    { ...category, id: 3, title: 'Game of the Year' },
    { ...category, id: 12, title: 'Best indie' },
  ];
  const navResults = {
    ballotsCount: 1,
    categories: {
      7: { voters: 1, rows: [{ nomineeId: 10, place: 1, votes: 1 }] },
      3: { voters: 1, rows: [{ nomineeId: 10, place: 1, votes: 1 }] },
      12: { voters: 1, rows: [{ nomineeId: 10, place: 1, votes: 1 }] },
    },
  };

  function renderResults(status = 'closed') {
    return render(
      <VotingApp
        voting={{ slug: 'goty', status, ballotUrl: '/vote/goty/ballot' }}
        categories={categories}
        results={navResults}
        strings={{
          results_nav: 'Nominations',
          back_to_nav: 'Back to all nominations',
        }}
        signInUrl="/enter"
      />,
    );
  }

  let scrollIntoView;

  beforeEach(() => {
    request.mockResolvedValue({
      json: () =>
        Promise.resolve({ signedIn: false, eligible: false, ballot: null }),
    });
    scrollIntoView = jest.fn();
    Element.prototype.scrollIntoView = scrollIntoView;
  });

  afterEach(() => {
    window.history.replaceState(null, '', '/');
    delete Element.prototype.scrollIntoView;
  });

  it('links to every nomination in page order', async () => {
    const { container } = renderResults();
    await waitFor(() => expect(request).toHaveBeenCalled());

    const nav = screen.getByRole('navigation', { name: 'Nominations' });
    const links = within(nav).getAllByRole('link');
    expect(links.map((link) => link.textContent)).toEqual([
      '1Best story',
      '2Game of the Year',
      '3Best indie',
    ]);
    expect(links.map((link) => link.getAttribute('href'))).toEqual([
      '#voting-results-7',
      '#voting-results-3',
      '#voting-results-12',
    ]);

    const sections = [
      ...container.querySelectorAll('.voting-results__category'),
    ];
    expect(sections.map((section) => section.id)).toEqual([
      'voting-results-7',
      'voting-results-3',
      'voting-results-12',
    ]);
    sections.forEach((section, index) => {
      expect(container.querySelector(links[index].getAttribute('href'))).toBe(
        section,
      );
    });
  });

  it('ends every nomination with a link back to the list', async () => {
    const { container } = renderResults();
    await waitFor(() => expect(request).toHaveBeenCalled());

    const nav = screen.getByRole('navigation', { name: 'Nominations' });
    container
      .querySelectorAll('.voting-results__category')
      .forEach((section) => {
        const back = within(section).getByRole('link', {
          name: 'Back to all nominations',
        });
        expect(back.getAttribute('href')).toBe(`#${nav.id}`);
      });
  });

  it('lands on the nomination a shared link points to', async () => {
    window.history.replaceState(null, '', '/vote/goty#voting-results-3');
    renderResults();
    await waitFor(() => expect(scrollIntoView).toHaveBeenCalledTimes(1));

    expect(scrollIntoView.mock.instances[0].id).toBe('voting-results-3');
  });

  it('ignores the hash while the vote, not the results, is shown', async () => {
    window.history.replaceState(null, '', '/vote/goty#voting-results-3');
    renderResults('open');
    await waitFor(() => expect(request).toHaveBeenCalled());

    expect(
      screen.queryByRole('navigation', { name: 'Nominations' }),
    ).not.toBeInTheDocument();
    expect(scrollIntoView).not.toHaveBeenCalledWith({ block: 'start' });
  });

  it('follows the hash only the first time the results show', async () => {
    window.history.replaceState(null, '', '/vote/goty#voting-results-3');
    renderResults();
    await waitFor(() => expect(scrollIntoView).toHaveBeenCalledTimes(1));

    fireEvent.click(screen.getByRole('button', { name: 'back_to_voting' }));
    scrollIntoView.mockClear();
    fireEvent.click(screen.getByRole('button', { name: 'show_results' }));

    expect(
      screen.getByRole('navigation', { name: 'Nominations' }),
    ).toBeInTheDocument();
    expect(scrollIntoView).not.toHaveBeenCalledWith({ block: 'start' });
  });
});

describe('VotingApp thanks view', () => {
  const shareUrl = '/vote/goty/u/alice/abc123';

  beforeEach(() => {
    window.HTMLElement.prototype.scrollIntoView = jest.fn();
    request.mockImplementation((_url, options) =>
      Promise.resolve(
        options.method === 'PUT'
          ? {
              ok: true,
              json: () =>
                Promise.resolve({
                  ballot: {
                    submittedAt: '2026-11-22T12:00:00Z',
                    selections: { 1: { nominee_ids: [10], other: null } },
                  },
                  shareUrl,
                }),
            }
          : {
              json: () =>
                Promise.resolve({
                  signedIn: true,
                  eligible: true,
                  ballot: null,
                }),
            },
      ),
    );
  });

  it('shows the portrait vote card at its own ratio once it has loaded', async () => {
    const { container } = renderApp('open', null);
    await waitFor(() => expect(request).toHaveBeenCalled());

    fireEvent.click(screen.getByRole('button', { name: 'Clair' }));
    fireEvent.click(screen.getByRole('button', { name: /to_summary/ }));
    const submit = screen.getByRole('button', { name: 'submit' });
    await waitFor(() => expect(submit).not.toBeDisabled());
    fireEvent.click(submit);

    const image = await screen.findByAltText('share_image_alt');
    expect(image).toHaveAttribute('src', `${shareUrl}/image?attempt=0`);
    expect(image).not.toHaveAttribute('width');
    expect(image).not.toHaveAttribute('height');
    const preview = container.querySelector('.voting-share__preview');
    expect(preview).toHaveClass('voting-share__preview--loading');
    expect(screen.getByText('image_generating')).toBeInTheDocument();

    fireEvent.load(image);
    expect(preview).not.toHaveClass('voting-share__preview--loading');
    expect(screen.queryByText('image_generating')).not.toBeInTheDocument();
    expect(
      screen.getByRole('link', { name: 'share_download' }),
    ).toHaveAttribute('href', `${shareUrl}/image`);
  });
});

describe('VotingApp nomination limit', () => {
  const multi = {
    ...category,
    id: 3,
    title: 'Best shooter',
    maxChoices: 2,
    nominees: [
      { id: 30, title: 'Doom', imageUrl: null },
      { id: 31, title: 'Quake', imageUrl: null },
      { id: 32, title: 'Halo', imageUrl: null },
    ],
  };

  function renderStep(categories) {
    return render(
      <VotingApp
        voting={{ slug: 'limits', status: 'open', ballotUrl: '/vote/x/ballot' }}
        categories={categories}
        results={null}
        strings={{
          limit_reached: 'You can pick at most %{count} here.',
          selected_count: 'Selected: %{count} of %{max}',
        }}
        signInUrl="/enter"
      />,
    );
  }

  const card = (name) => screen.getByRole('button', { name });
  const stepNav = (container) => container.querySelector('.voting-step__nav');

  beforeEach(() => {
    window.localStorage.clear();
    request.mockResolvedValue({
      json: () =>
        Promise.resolve({ signedIn: false, eligible: false, ballot: null }),
    });
  });

  it('keeps the other cards focusable but aria-disabled once the nomination is full', async () => {
    renderStep([multi]);
    await waitFor(() => expect(request).toHaveBeenCalled());

    expect(card('Halo')).not.toHaveAttribute('aria-disabled');
    fireEvent.click(card('Doom'));
    fireEvent.click(card('Quake'));

    expect(card('Halo')).not.toBeDisabled();
    expect(card('Halo')).toHaveAttribute('aria-disabled', 'true');
    expect(card('Doom')).not.toHaveAttribute('aria-disabled');
    expect(card('Quake')).not.toHaveAttribute('aria-disabled');
  });

  it('explains the limit in the step nav and keeps the selection when one more card is tapped', async () => {
    const { container } = renderStep([multi]);
    await waitFor(() => expect(request).toHaveBeenCalled());

    fireEvent.click(card('Doom'));
    fireEvent.click(card('Quake'));
    const status = within(stepNav(container)).getByRole('status');
    expect(status).toBeEmptyDOMElement();

    fireEvent.click(card('Halo'));

    expect(status).toHaveTextContent('You can pick at most 2 here.');
    expect(card('Halo')).toHaveAttribute('aria-pressed', 'false');
    expect(card('Doom')).toHaveAttribute('aria-pressed', 'true');
    expect(card('Quake')).toHaveAttribute('aria-pressed', 'true');
    expect(stepNav(container)).toHaveTextContent('Selected: 2 of 2');

    // The next successful action clears the message.
    fireEvent.click(card('Doom'));
    expect(status).toBeEmptyDOMElement();
    expect(card('Halo')).not.toHaveAttribute('aria-disabled');
  });

  it('shows the selected count in the step nav of a multi-pick nomination only', async () => {
    const { container } = renderStep([multi, category]);
    await waitFor(() => expect(request).toHaveBeenCalled());

    expect(stepNav(container)).toHaveTextContent('Selected: 0 of 2');
    fireEvent.click(card('Doom'));
    expect(stepNav(container)).toHaveTextContent('Selected: 1 of 2');

    window.HTMLElement.prototype.scrollIntoView = jest.fn();
    fireEvent.click(
      within(stepNav(container)).getByRole('button', { name: /next/ }),
    );
    expect(screen.getByRole('button', { name: 'Clair' })).toBeInTheDocument();
    expect(stepNav(container)).not.toHaveTextContent('Selected:');
  });
});

describe('VotingApp stale CSRF token', () => {
  const rejected = {
    ok: false,
    status: 422,
    json: () => Promise.resolve({ error: 'Invalid authenticity token' }),
  };
  const invalid = {
    ok: false,
    status: 422,
    json: () => Promise.resolve({ errors: { base: ['closed'] } }),
  };
  const saved = {
    ok: true,
    status: 200,
    json: () =>
      Promise.resolve({
        ballot: {
          submittedAt: '2026-11-22T12:00:00Z',
          selections: { 1: { nominee_ids: [10], other: null } },
        },
        shareUrl: '/vote/goty/u/alice/abc123',
      }),
  };

  function mockServer(putResponses) {
    request.mockImplementation((url, options) => {
      if (options.method === 'PUT') {
        return Promise.resolve(putResponses.shift());
      }
      if (url === '/async_info/base_data') {
        return Promise.resolve({
          ok: true,
          json: () => Promise.resolve({ token: 'fresh-token' }),
        });
      }
      return Promise.resolve({
        json: () =>
          Promise.resolve({ signedIn: true, eligible: true, ballot: null }),
      });
    });
  }

  const puts = () => request.mock.calls.filter(([, o]) => o.method === 'PUT');
  const refreshes = () =>
    request.mock.calls.filter(([url]) => url === '/async_info/base_data');

  async function vote() {
    renderApp('open', null);
    await waitFor(() => expect(request).toHaveBeenCalled());
    fireEvent.click(screen.getByRole('button', { name: 'Clair' }));
    fireEvent.click(screen.getByRole('button', { name: /to_summary/ }));
    const submit = screen.getByRole('button', { name: 'submit' });
    await waitFor(() => expect(submit).not.toBeDisabled());
    fireEvent.click(submit);
  }

  let meta;

  beforeEach(() => {
    request.mockReset();
    window.localStorage.clear();
    window.HTMLElement.prototype.scrollIntoView = jest.fn();
    meta = document.createElement('meta');
    meta.setAttribute('name', 'csrf-token');
    meta.setAttribute('content', 'stale-token');
    document.head.appendChild(meta);
  });

  afterEach(() => {
    meta.remove();
  });

  it('refreshes the token once and retries the vote with it', async () => {
    mockServer([rejected, saved]);
    await vote();

    expect(await screen.findByAltText('share_image_alt')).toBeInTheDocument();
    expect(refreshes()).toHaveLength(1);
    expect(puts()).toHaveLength(2);
    expect(puts()[0][1].csrfToken).toBeUndefined();
    expect(puts()[1][1].csrfToken).toBe('fresh-token');
    expect(meta).toHaveAttribute('content', 'fresh-token');
  });

  it('does not retry a ballot the server found invalid', async () => {
    mockServer([invalid, saved]);
    await vote();

    expect(await screen.findByText('error_closed')).toBeInTheDocument();
    expect(puts()).toHaveLength(1);
    expect(refreshes()).toHaveLength(0);
  });

  it('shows the error when the retry is rejected too', async () => {
    mockServer([rejected, rejected, saved]);
    await vote();

    expect(await screen.findByText('error_generic')).toBeInTheDocument();
    expect(puts()).toHaveLength(2);
    expect(refreshes()).toHaveLength(1);
    expect(screen.queryByAltText('share_image_alt')).not.toBeInTheDocument();
  });
});

describe('VotingApp return after signing up', () => {
  const MARKER = 'return_after_signup';
  const marker = () => JSON.parse(window.localStorage.getItem(MARKER));
  const setMarker = (source = 'voting:goty') =>
    window.localStorage.setItem(
      MARKER,
      JSON.stringify({
        path: '/vote/goty',
        source,
        time: new Date().toISOString(),
      }),
    );
  const setDraft = () =>
    window.localStorage.setItem(
      'voting-draft:goty',
      JSON.stringify({ 1: { ids: [10], other: '' } }),
    );
  const savedBallot = {
    submittedAt: '2026-11-22T12:00:00Z',
    selections: { 1: { nominee_ids: [10], other: null } },
  };
  const onSummary = () =>
    screen.queryByRole('heading', { name: 'summary_title' });
  const onFirstNomination = () =>
    screen.queryByRole('heading', { name: 'Game of the Year' });
  // Lets the ballot response (a resolved promise chain) finish rendering.
  const settle = () =>
    act(() => new Promise((resolve) => setTimeout(resolve, 0)));

  function mockBallot(ballotResponse) {
    request.mockImplementation((_url, options) =>
      Promise.resolve(
        options.method === 'PUT'
          ? {
              ok: true,
              status: 200,
              json: () =>
                Promise.resolve({
                  ballot: savedBallot,
                  shareUrl: '/vote/goty/u/alice/abc123',
                }),
            }
          : { json: () => Promise.resolve(ballotResponse) },
      ),
    );
  }

  const signedIn = (extra = {}) => {
    document.body.dataset.userStatus = 'logged-in';
    mockBallot({ signedIn: true, eligible: true, ballot: null, ...extra });
  };

  const guest = () => {
    document.body.dataset.userStatus = 'logged-out';
    mockBallot({ signedIn: false, eligible: false, ballot: null });
  };

  beforeEach(() => {
    request.mockReset();
    window.localStorage.clear();
    window.HTMLElement.prototype.scrollIntoView = jest.fn();
    window.history.pushState({}, '', '/vote/goty');
    window.showLoginModal = jest.fn();
  });

  afterEach(() => {
    delete document.body.dataset.userStatus;
    delete window.showLoginModal;
    window.history.pushState({}, '', '/');
  });

  it('remembers the voting when a guest picks a game', async () => {
    guest();
    renderApp('open', null);
    await waitFor(() => expect(request).toHaveBeenCalled());

    fireEvent.click(screen.getByRole('button', { name: 'Clair' }));

    expect(marker()).toEqual({
      path: '/vote/goty',
      source: 'voting:goty',
      time: expect.any(String),
    });
  });

  it('remembers the voting when a guest with an earlier draft presses the vote button', async () => {
    guest();
    setDraft();
    renderApp('open', null);
    await waitFor(() => expect(request).toHaveBeenCalled());

    fireEvent.click(screen.getByRole('button', { name: /to_summary/ }));
    expect(marker()).toBeNull();
    const signIn = screen.getByRole('button', { name: 'sign_in_to_vote' });
    await waitFor(() => expect(signIn).not.toBeDisabled());
    fireEvent.click(signIn);

    expect(window.showLoginModal).toHaveBeenCalled();
    expect(marker()).toMatchObject({
      path: '/vote/goty',
      source: 'voting:goty',
    });
  });

  it.each(['upcoming', 'closed'])(
    'does not remember a voting that takes no votes (%s)',
    async (status) => {
      guest();
      setDraft();
      renderApp(status, null);
      await waitFor(() => expect(request).toHaveBeenCalled());

      // Read-only cards are not buttons; clicking one changes nothing.
      fireEvent.click(screen.getByLabelText('Clair'));
      fireEvent.click(screen.getByRole('button', { name: /to_summary/ }));

      expect(onSummary()).toBeInTheDocument();
      expect(
        screen.queryByRole('button', { name: 'sign_in_to_vote' }),
      ).not.toBeInTheDocument();
      expect(marker()).toBeNull();
    },
  );

  it('does not remember the voting for a signed-in member', async () => {
    signedIn();
    renderApp('open', null);
    await waitFor(() => expect(request).toHaveBeenCalled());

    fireEvent.click(screen.getByRole('button', { name: 'Clair' }));

    expect(marker()).toBeNull();
  });

  it('opens on the summary for a member back from signing up and keeps the marker until the vote is sent', async () => {
    signedIn();
    setMarker();
    setDraft();
    const { unmount } = renderApp('open', null);

    expect(
      await screen.findByRole('heading', { name: 'summary_title' }),
    ).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'submit' })).toBeInTheDocument();
    // Onboarding may still come first (a reload before it sends the member
    // to /onboarding), and it needs the marker to bring them back.
    expect(marker()).toMatchObject({ source: 'voting:goty' });

    unmount();
    renderApp('open', null);

    expect(
      await screen.findByRole('heading', { name: 'summary_title' }),
    ).toBeInTheDocument();
    expect(marker()).toMatchObject({ source: 'voting:goty' });
  });

  it('opens on the first nomination without a marker', async () => {
    signedIn();
    setDraft();
    renderApp('open', null);
    await waitFor(() => expect(request).toHaveBeenCalled());
    await waitFor(() =>
      expect(screen.getByRole('button', { name: 'Clair' })).toHaveAttribute(
        'aria-pressed',
        'true',
      ),
    );

    expect(onFirstNomination()).toBeInTheDocument();
    expect(onSummary()).not.toBeInTheDocument();
  });

  it('opens on the first nomination with a marker but no draft', async () => {
    signedIn();
    setMarker();
    renderApp('open', null);
    await waitFor(() => expect(request).toHaveBeenCalled());
    await settle();

    expect(onFirstNomination()).toBeInTheDocument();
    expect(onSummary()).not.toBeInTheDocument();
    expect(marker()).toMatchObject({ source: 'voting:goty' });
  });

  it('ignores a marker left by another voting', async () => {
    signedIn();
    setMarker('voting:other');
    setDraft();
    renderApp('open', null);
    await waitFor(() => expect(request).toHaveBeenCalled());
    await waitFor(() =>
      expect(screen.getByRole('button', { name: 'Clair' })).toHaveAttribute(
        'aria-pressed',
        'true',
      ),
    );

    expect(onFirstNomination()).toBeInTheDocument();
    expect(marker()).toMatchObject({ source: 'voting:other' });
  });

  it('does not jump for a member whose ballot is already submitted, and forgets the marker', async () => {
    signedIn({ ballot: savedBallot, shareUrl: '/vote/goty/u/alice/abc123' });
    setMarker();
    setDraft();
    renderApp('open', null);
    await waitFor(() => expect(marker()).toBeNull());

    expect(onFirstNomination()).toBeInTheDocument();
    expect(onSummary()).not.toBeInTheDocument();
  });

  it('does not jump once the visitor has moved before the ballot arrived', async () => {
    document.body.dataset.userStatus = 'logged-in';
    let answer;
    request.mockImplementation(
      () =>
        new Promise((resolve) => {
          answer = resolve;
        }),
    );
    setMarker();
    setDraft();
    renderApp('open', null);
    await waitFor(() => expect(request).toHaveBeenCalled());

    fireEvent.click(screen.getByRole('button', { name: /Game of the Year/ }));
    answer({
      json: () =>
        Promise.resolve({ signedIn: true, eligible: true, ballot: null }),
    });
    await settle();

    expect(onFirstNomination()).toBeInTheDocument();
    expect(onSummary()).not.toBeInTheDocument();
    expect(marker()).toMatchObject({ source: 'voting:goty' });
  });

  it('shows why an unconfirmed member cannot vote yet on the summary', async () => {
    signedIn({ eligible: false, reason: 'unconfirmed' });
    setMarker();
    setDraft();
    renderApp('open', null);

    expect(
      await screen.findByRole('heading', { name: 'summary_title' }),
    ).toBeInTheDocument();
    expect(screen.getByText('reason_unconfirmed')).toBeInTheDocument();
    expect(
      screen.queryByRole('button', { name: 'submit' }),
    ).not.toBeInTheDocument();
  });

  it('forgets the marker once the vote is sent', async () => {
    signedIn();
    renderApp('open', null);
    await waitFor(() => expect(request).toHaveBeenCalled());
    // Written in another tab, after this page asked for the ballot.
    setMarker();

    fireEvent.click(screen.getByRole('button', { name: 'Clair' }));
    fireEvent.click(screen.getByRole('button', { name: /to_summary/ }));
    const submit = screen.getByRole('button', { name: 'submit' });
    await waitFor(() => expect(submit).not.toBeDisabled());
    fireEvent.click(submit);

    expect(await screen.findByAltText('share_image_alt')).toBeInTheDocument();
    expect(marker()).toBeNull();
  });
});

describe('VotingApp picks on the profile', () => {
  const ballotUrl = '/vote/goty/ballot';
  const visibilityUrl = '/vote/goty/ballot/visibility';
  const sentBallot = (showOnProfile) => ({
    submittedAt: '2026-11-22T12:00:00Z',
    selections: { 1: { nominee_ids: [10], other: null } },
    showOnProfile,
  });

  // server.ballot: the stored ballot; server.patch: the PATCH response
  function mockServer({ ballot = null, patch = { showOnProfile: true } } = {}) {
    request.mockImplementation((url, options) => {
      if (options.method === 'PUT') {
        return Promise.resolve({
          ok: true,
          status: 200,
          json: () =>
            Promise.resolve({
              ballot: sentBallot(options.body.show_on_profile ?? false),
              shareUrl: '/vote/goty/u/alice/abc123',
            }),
        });
      }
      if (options.method === 'PATCH') {
        return Promise.resolve(
          patch
            ? { ok: true, status: 200, json: () => Promise.resolve(patch) }
            : {
                ok: false,
                status: 404,
                json: () =>
                  Promise.resolve({ errors: { base: ['no_ballot'] } }),
              },
        );
      }
      return Promise.resolve({
        json: () => Promise.resolve({ signedIn: true, eligible: true, ballot }),
      });
    });
  }

  function renderWithBlock(status, { block = true, publishedResults } = {}) {
    return render(
      <VotingApp
        voting={{
          slug: 'goty',
          status,
          ballotUrl,
          ballotVisibilityUrl: visibilityUrl,
          ...(block ? { profileBlockUntilText: '30 січня 2027' } : {}),
        }}
        categories={[category]}
        results={publishedResults}
        strings={{ show_on_profile: 'Show on my profile until %{date}' }}
        signInUrl="/enter"
      />,
    );
  }

  const checkbox = () =>
    screen.queryByRole('checkbox', {
      name: 'Show on my profile until 30 січня 2027',
    });
  const calls = (method) =>
    request.mock.calls.filter(([, o]) => o.method === method);

  async function toSummary() {
    await waitFor(() => expect(request).toHaveBeenCalled());
    fireEvent.click(screen.getByRole('button', { name: 'Clair' }));
    fireEvent.click(screen.getByRole('button', { name: /to_summary/ }));
  }

  async function send() {
    const submit = screen.getByRole('button', { name: 'submit' });
    await waitFor(() => expect(submit).not.toBeDisabled());
    fireEvent.click(submit);
    await screen.findByAltText('share_image_alt');
  }

  beforeEach(() => {
    request.mockReset();
    window.localStorage.clear();
    window.HTMLElement.prototype.scrollIntoView = jest.fn();
  });

  it('is checked on the summary of a ballot that was never sent and goes with the vote', async () => {
    mockServer();
    renderWithBlock('open');
    await toSummary();

    expect(checkbox()).toBeChecked();
    await send();

    expect(calls('PUT')[0][1].body.show_on_profile).toBe(true);
    expect(calls('PATCH')).toHaveLength(0);
  });

  it('sends false when the voter unchecks it before voting', async () => {
    mockServer();
    renderWithBlock('open');
    await toSummary();

    fireEvent.click(checkbox());
    expect(checkbox()).not.toBeChecked();
    await send();

    expect(calls('PUT')[0][1].body.show_on_profile).toBe(false);
    expect(calls('PATCH')).toHaveLength(0);
  });

  it('cannot be changed while the vote is being sent, then shows what was saved', async () => {
    let finishPut;
    request.mockImplementation((_url, options) => {
      if (options.method === 'PUT') {
        return new Promise((resolve) => {
          finishPut = () =>
            resolve({
              ok: true,
              status: 200,
              json: () =>
                Promise.resolve({
                  ballot: sentBallot(false),
                  shareUrl: '/vote/goty/u/alice/abc123',
                }),
            });
        });
      }
      return Promise.resolve({
        json: () =>
          Promise.resolve({ signedIn: true, eligible: true, ballot: null }),
      });
    });
    renderWithBlock('open');
    await toSummary();

    const submit = screen.getByRole('button', { name: 'submit' });
    await waitFor(() => expect(submit).not.toBeDisabled());
    fireEvent.click(submit);

    await waitFor(() => expect(checkbox()).toBeDisabled());
    expect(checkbox()).toBeChecked();

    await act(async () => finishPut());
    await screen.findByAltText('share_image_alt');
    expect(checkbox()).not.toBeDisabled();
    expect(checkbox()).not.toBeChecked();
    expect(calls('PATCH')).toHaveLength(0);
  });

  it('says nothing about it and sends nothing while the voting has no block', async () => {
    mockServer();
    renderWithBlock('open', { block: false });
    await toSummary();

    expect(screen.queryByRole('checkbox')).not.toBeInTheDocument();
    await send();

    expect(calls('PUT')[0][1].body).not.toHaveProperty('show_on_profile');
  });

  it('can be switched later from the thanks view', async () => {
    mockServer({ patch: { showOnProfile: false } });
    renderWithBlock('open');
    await toSummary();
    await send();

    expect(checkbox()).toBeChecked();
    fireEvent.click(checkbox());

    await waitFor(() => expect(calls('PATCH')).toHaveLength(1));
    expect(calls('PATCH')[0][0]).toBe(visibilityUrl);
    expect(calls('PATCH')[0][1].body).toEqual({ show_on_profile: false });
    await waitFor(() => expect(checkbox()).not.toBeChecked());
  });

  it('shows the stored choice of a closed voting and saves a change straight away', async () => {
    mockServer({ ballot: sentBallot(false), patch: { showOnProfile: true } });
    renderWithBlock('closed');

    await waitFor(() => expect(checkbox()).toBeInTheDocument());
    expect(checkbox()).not.toBeChecked();
    fireEvent.click(checkbox());

    await waitFor(() => expect(checkbox()).toBeChecked());
    expect(calls('PATCH')[0][1].body).toEqual({ show_on_profile: true });
    expect(calls('PUT')).toHaveLength(0);
  });

  it('offers it above published results to a member who voted', async () => {
    mockServer({ ballot: sentBallot(true) });
    renderWithBlock('closed', { publishedResults: results });

    await waitFor(() => expect(checkbox()).toBeChecked());
    expect(screen.getByText('results_title')).toBeInTheDocument();
  });

  it('is not offered on a closed voting to a member who did not vote', async () => {
    mockServer();
    renderWithBlock('closed');
    await waitFor(() => expect(request).toHaveBeenCalled());
    await act(() => new Promise((resolve) => setTimeout(resolve, 0)));

    expect(screen.queryByRole('checkbox')).not.toBeInTheDocument();
  });

  it('puts the box back and says so when the change is not saved', async () => {
    mockServer({ ballot: sentBallot(true), patch: null });
    renderWithBlock('closed');

    await waitFor(() => expect(checkbox()).toBeChecked());
    fireEvent.click(checkbox());

    expect(await screen.findByRole('alert')).toHaveTextContent(
      'show_on_profile_error',
    );
    expect(checkbox()).toBeChecked();
  });
});

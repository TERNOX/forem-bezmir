import { waitFor } from '@testing-library/preact';
import '@testing-library/jest-dom';
import { request } from '@utilities/http';

jest.mock('@utilities/http', () => ({ request: jest.fn() }));

const payload = JSON.stringify({
  url: '/giveaways/mine.json',
  locale: 'en',
  strings: { mine_empty: 'Nothing here yet', loading: 'Loading' },
});
const page = () => {
  const root = document.createElement('div');
  root.id = 'my-giveaway-games';
  root.className = 'giveaway-app giveaway-app--loading';
  root.dataset.giveaway = payload;
  return root;
};

describe('giveaway pack', () => {
  it('starts with the page, stops when it is left and starts anew on the way back', async () => {
    const listeners = {};
    window.InstantClick = {
      on: (event, callback) => (listeners[event] = callback),
    };
    request.mockResolvedValue({
      ok: true,
      status: 200,
      json: async () => ({ signedIn: true, awards: [] }),
    });
    const root = page();
    document.body.replaceChildren(root);
    await import('../giveaway');
    await waitFor(() => expect(root).toHaveTextContent('Nothing here yet'));
    expect(request).toHaveBeenCalledTimes(1);
    expect(root).not.toHaveClass('giveaway-app--loading');

    document.body.replaceChildren();
    listeners.change();
    expect(root).toBeEmptyDOMElement();

    document.body.replaceChildren(root);
    listeners.restore();
    await waitFor(() => expect(root).toHaveTextContent('Nothing here yet'));
    expect(request).toHaveBeenCalledTimes(2);

    // InstantClick runs the scripts of the page again.
    jest.resetModules();
    await import('../giveaway');
    expect(request).toHaveBeenCalledTimes(2);
    // Both imports load every module anew, which is slow on a slow disk.
  }, 30000);
});

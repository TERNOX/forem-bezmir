import { h } from 'preact';
import { fireEvent, render, screen, waitFor } from '@testing-library/preact';
import '@testing-library/jest-dom';
import { AwardCard } from '../AwardCard';
import { createMessages } from '../messages';
import { request } from '@utilities/http';

jest.mock('@utilities/http', () => ({ request: jest.fn() }));

const CODE = 'AAAAA-BBBBB-CCCCC';
const texts = createMessages(
  {
    show_key: 'Show the key',
    copy_key: 'Copy',
    key_copied: 'Copied.',
    copy_failed: 'Copy it by hand.',
    activate_steam: 'Activate on Steam',
    activate_elsewhere: 'Activate on %{platform}.',
    new_tab: 'new tab',
    status_pending: 'Sent by hand, not sent yet.',
    status_held: 'Being checked.',
    status_sent: 'Sent to you.',
    status_sent_message: 'Sent, with a message.',
    status_revoked: 'Taken back.',
    revoke_reason: 'Reason: %{reason}',
    show_message: 'Show the message',
    message_label: 'Message about %{title}',
    message_copied: 'Message copied.',
    note_label: 'Anything to add?',
    note_private: 'Only the organizer sees it.',
    note_save: 'Save',
    note_saved: 'Saved.',
    credits: { one: '%{count} credit', other: '%{count} credits' },
    paid: 'Taken for %{credits}.',
    credits_returned: '%{credits} are back.',
    error_not_ready: 'Something has changed.',
    error_offline: 'No connection.',
  },
  'en',
);
const base = {
  id: 5,
  itemId: 1,
  title: 'Hades',
  placeholderTone: 2,
  platform: 'steam',
  delivery: 'key',
  status: 'delivered',
};
const show = (award) =>
  render(<AwardCard award={{ ...base, ...award }} texts={texts} />);
const answer = (status, data) =>
  request.mockResolvedValue({
    status,
    ok: status < 400,
    json: async () => data,
  });

describe('AwardCard', () => {
  beforeEach(() => request.mockReset());

  it('says what a game cost, and when the credits came back', () => {
    const page = show({ paidCredits: 250 });
    expect(screen.getByText('Taken for 250 credits.')).toBeInTheDocument();
    expect(screen.queryByText(/are back/)).toBeNull();
    page.unmount();

    const free = show({ paidCredits: 0, status: 'revoked' });
    expect(screen.queryByText(/credit/)).toBeNull();
    free.unmount();

    show({ paidCredits: 250, status: 'revoked', creditsReturned: true });
    expect(screen.getByText('250 credits are back.')).toBeInTheDocument();
  });

  it('links to the giveaway only when it has a page', () => {
    const from = { giveawayTitle: 'Winter', takenAt: '2026-12-24T10:00:00Z' };
    const page = show({ ...from, giveawayUrl: '/giveaways/winter' });
    expect(screen.getByRole('link', { name: 'Winter' })).toHaveAttribute(
      'href',
      '/giveaways/winter',
    );
    page.unmount();

    show({ ...from, giveawayUrl: null });
    expect(screen.getByText(/Winter/).closest('a')).toBeNull();
  });

  it('asks for the key only when told to, and never links to it', async () => {
    const activateUrl = `https://store.steampowered.com/account/registerkey?key=${CODE}`;
    answer(200, { code: CODE, activateUrl });
    navigator.clipboard = { writeText: jest.fn().mockResolvedValue() };
    window.open = jest.fn();
    const { container } = show();
    expect(request).not.toHaveBeenCalled();

    fireEvent.click(
      screen.getByRole('button', { name: 'Show the key: Hades' }),
    );
    const code = await screen.findByText(CODE);
    expect(request).toHaveBeenCalledWith(
      '/giveaways/awards/5/reveal',
      expect.objectContaining({ method: 'POST' }),
    );
    await waitFor(() => expect(code).toHaveFocus());

    fireEvent.click(screen.getByRole('button', { name: 'Copy' }));
    expect(await screen.findByText('Copied.')).toBeInTheDocument();
    expect(navigator.clipboard.writeText).toHaveBeenCalledWith(CODE);

    const link = screen.getByRole('link', { name: /Activate on Steam/ });
    expect(container.querySelector(`[href*="${CODE}"]`)).toBeNull();
    fireEvent.click(link);
    expect(window.open).toHaveBeenCalledWith(
      activateUrl,
      '_blank',
      'noopener,noreferrer',
    );
  });

  it('helps when copying does not work, and names other stores', async () => {
    answer(200, { code: CODE, activateUrl: null });
    navigator.clipboard = {
      writeText: jest.fn().mockRejectedValue(new Error()),
    };
    show({ platform: 'gog' });
    fireEvent.click(screen.getByRole('button', { name: /Show the key/ }));
    expect(await screen.findByText('Activate on GOG.')).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Copy' }));
    expect(await screen.findByText('Copy it by hand.')).toBeInTheDocument();
  });

  it('keeps the button when the key did not come', async () => {
    answer(422, { error: 'not_ready' });
    show();
    const button = screen.getByRole('button', { name: /Show the key/ });
    fireEvent.click(button);
    expect(
      await screen.findByText('Something has changed.'),
    ).toBeInTheDocument();
    expect(button).toHaveAttribute('aria-disabled', 'false');
  });

  it('takes a note for a prize that is sent by hand', async () => {
    answer(200, { id: 5 });
    show({
      status: 'pending',
      delivery: 'manual',
      winnerPrompt: 'Your Steam name?',
    });
    expect(screen.getByText('Sent by hand, not sent yet.')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: /Show the key/ })).toBeNull();
    expect(
      screen.getByLabelText('Your Steam name?'),
    ).toHaveAccessibleDescription('Only the organizer sees it.');

    fireEvent.input(screen.getByLabelText('Your Steam name?'), {
      target: { value: 'gabe' },
    });
    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    expect(await screen.findByText('Saved.')).toBeInTheDocument();
    expect(request).toHaveBeenCalledWith(
      '/giveaways/awards/5',
      expect.objectContaining({
        method: 'PATCH',
        body: { winner_note: 'gabe' },
      }),
    );
  });

  it('shows what came with a gift that was sent, on request', async () => {
    answer(200, { code: 'CODE-1\nEnjoy!', activateUrl: null });
    navigator.clipboard = { writeText: jest.fn().mockResolvedValue() };
    show({ delivery: 'manual', platform: 'gog', hasMessage: true });
    expect(screen.getByText('Sent, with a message.')).toBeInTheDocument();
    fireEvent.click(
      screen.getByRole('button', { name: 'Show the message: Hades' }),
    );
    expect(await screen.findByText(/CODE-1/)).toBeInTheDocument();
    expect(screen.queryByText('Activate on GOG.')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Copy' }));
    expect(await screen.findByText('Message copied.')).toBeInTheDocument();
  });

  it('has nothing to open when the gift came another way', () => {
    show({ delivery: 'manual', hasMessage: false });
    expect(screen.getByText('Sent to you.')).toBeInTheDocument();
    expect(screen.queryByRole('button')).toBeNull();
  });

  it('says why a prize was taken back', () => {
    const { unmount } = show({
      status: 'revoked',
      revokeReason: 'Two accounts',
    });
    expect(screen.getByText('Reason: Two accounts')).toBeInTheDocument();
    unmount();
    show({ status: 'revoked', revokeReason: null });
    expect(screen.getByText('Taken back.')).toBeInTheDocument();
    expect(screen.queryByText(/Reason/)).toBeNull();
  });

  it('only tells the state of a prize that is being checked', () => {
    show({ status: 'held' });
    expect(screen.getByText('Being checked.')).toBeInTheDocument();
    expect(screen.queryByRole('button')).toBeNull();
  });
});

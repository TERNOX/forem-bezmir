import '@testing-library/jest-dom';
import { initializeGamingAccountCopy } from '../gamingAccountCopy';

describe('initializeGamingAccountCopy', () => {
  const button = () => document.querySelector('button');
  const status = () => document.querySelector('[role=status]').textContent;
  const flush = async () => {
    for (let i = 0; i < 10; i++) await Promise.resolve();
  };

  beforeEach(() => {
    jest.useFakeTimers();
    document.body.innerHTML = `
      <span>
        <span class="js-gaming-account-code">SW-1234-5678-9012</span>
        <button class="js-gaming-account-copy" data-code="SW-1234-5678-9012" data-copied="Copied">
          <i class="js-copy-icon"></i><i class="js-copied-icon hidden"></i>
        </button>
        <span class="js-gaming-account-status" role="status"></span>
      </span>`;
  });

  afterEach(() => jest.useRealTimers());

  it('copies the code and confirms it for a moment', async () => {
    const writeText = jest.fn().mockResolvedValue();
    Object.assign(navigator, { clipboard: { writeText } });
    initializeGamingAccountCopy();

    button().click();
    await flush();

    expect(writeText).toHaveBeenCalledWith('SW-1234-5678-9012');
    expect(status()).toBe('Copied');
    expect(document.querySelector('.js-copy-icon')).toHaveClass('hidden');
    expect(document.querySelector('.js-copied-icon')).not.toHaveClass('hidden');

    jest.advanceTimersByTime(2000);

    expect(status()).toBe('');
    expect(document.querySelector('.js-copied-icon')).toHaveClass('hidden');
  });

  it('selects the code when the clipboard is unavailable', async () => {
    Object.assign(navigator, {
      clipboard: { writeText: jest.fn().mockRejectedValue(new Error('no')) },
    });
    initializeGamingAccountCopy();

    button().click();
    await flush();

    expect(status()).toBe('');
    expect(window.getSelection().toString()).toBe('SW-1234-5678-9012');
  });
});

import { copyToClipboard } from '@utilities/runtime';

const FEEDBACK_MS = 2000;

// Without clipboard access the code gets selected, ready for a manual copy.
const selectCode = (item) => {
  const code = item?.querySelector('.js-gaming-account-code');
  if (code) window.getSelection()?.selectAllChildren(code);
};

/**
 * Copy buttons next to the gaming accounts that have no page to link to
 * (Nintendo friend codes) on the public profile.
 */
export const initializeGamingAccountCopy = () => {
  document.querySelectorAll('.js-gaming-account-copy').forEach((button) => {
    const status = button.parentElement.querySelector(
      '.js-gaming-account-status',
    );
    const showCopied = (copied) => {
      button.querySelector('.js-copy-icon').classList.toggle('hidden', copied);
      button
        .querySelector('.js-copied-icon')
        .classList.toggle('hidden', !copied);
      status.textContent = copied ? button.dataset.copied : '';
    };
    let timer;

    button.addEventListener('click', async () => {
      try {
        await copyToClipboard(button.dataset.code);
      } catch {
        selectCode(button.parentElement);
        return;
      }

      showCopied(true);
      clearTimeout(timer);
      timer = setTimeout(() => showCopied(false), FEEDBACK_MS);
    });
  });
};

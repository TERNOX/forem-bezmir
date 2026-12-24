import { Application } from '@hotwired/stimulus';
import '@testing-library/jest-dom';
import GiveawayFormController from '../../controllers/giveaway_form_controller';
import GiveawayKeyController from '../../controllers/giveaway_key_controller';
import GiveawayPrizesController from '../../controllers/giveaway_prizes_controller';
import GiveawayTiersController from '../../controllers/giveaway_tiers_controller';

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));
const answer = (body, ok = true) =>
  Promise.resolve({ ok, json: () => Promise.resolve(body) });
const $ = (selector) => document.querySelector(selector);

describe('giveaway admin controllers', () => {
  let application;

  const start = async (html) => {
    document.head.innerHTML = '<meta name="csrf-token" content="token">';
    document.body.innerHTML = html;
    application = Application.start();
    application.register('giveaway-form', GiveawayFormController);
    application.register('giveaway-key', GiveawayKeyController);
    application.register('giveaway-prizes', GiveawayPrizesController);
    application.register('giveaway-tiers', GiveawayTiersController);
    await flush();
  };

  beforeEach(() => {
    global.fetch = jest.fn();
  });

  afterEach(() => application.stop());

  describe('form', () => {
    beforeEach(() =>
      start(`
        <form action="/import" data-controller="giveaway-form" data-action="giveaway-form#submit"
              data-giveaway-form-preview-url-value="/preview">
          <div class="hidden" tabindex="-1" data-giveaway-form-target="errors"></div>
          <textarea name="secret_lines" data-giveaway-form-target="text" data-action="giveaway-form#clearPreview"></textarea>
          <details><summary>Advanced</summary><input name="slug" pattern="[a-z]+"></details>
          <div data-giveaway-form-target="preview"></div>
          <button type="button" data-giveaway-form-target="previewButton" data-action="giveaway-form#preview">Check</button>
        </form>`),
    );

    it('shows errors as text and keeps what was typed', async () => {
      $('textarea').value = 'Hades | KEY';
      fetch.mockReturnValue(answer({ errors: ['<b>Wrong</b>'] }, false));
      $('form').dispatchEvent(new Event('submit', { cancelable: true }));
      await flush();

      expect($('[data-giveaway-form-target=errors]').textContent).toBe(
        '<b>Wrong</b>',
      );
      expect($('[data-giveaway-form-target=errors]')).not.toHaveClass('hidden');
      expect($('textarea').value).toBe('Hades | KEY');
      expect(fetch.mock.calls[0][1].headers['X-CSRF-Token']).toBe('token');
    });

    it('says so when there is no connection', async () => {
      fetch.mockRejectedValue(new Error('offline'));
      $('form').dispatchEvent(new Event('submit', { cancelable: true }));
      await flush();
      expect($('[data-giveaway-form-target=errors]').textContent).toMatch(
        /No connection/,
      );
    });

    it('shows a preview and drops it when the text changes', async () => {
      fetch.mockReturnValue(answer({ html: '<button>Add 1 key</button>' }));
      $('[data-giveaway-form-target=previewButton]').click();
      await flush();
      const preview = $('[data-giveaway-form-target=preview]');
      expect(fetch.mock.calls[0][0]).toBe('/preview');
      expect(preview.textContent).toBe('Add 1 key');
      expect($('[data-giveaway-form-target=previewButton]')).toHaveClass(
        'hidden',
      );

      $('textarea').dispatchEvent(new Event('input', { bubbles: true }));
      expect(preview.textContent).toBe('');
      expect($('[data-giveaway-form-target=previewButton]')).not.toHaveClass(
        'hidden',
      );
    });

    it('makes the preview again, with the ticked box, for "these are keys too"', async () => {
      const box =
        '<input type="checkbox" id="odd" name="doubtful" value="abc" data-action="giveaway-form#preview">';
      fetch.mockReturnValue(answer({ html: box }));
      $('[data-giveaway-form-target=previewButton]').click();
      await flush();
      expect(fetch.mock.calls[0][1].body.get('doubtful')).toBeNull();

      fetch.mockReturnValue(answer({ html: `${box} Add 2 keys` }));
      $('#odd').click();
      await flush();
      expect(fetch.mock.calls[1][0]).toBe('/preview');
      expect(fetch.mock.calls[1][1].body.get('doubtful')).toBe('abc');
      expect($('[data-giveaway-form-target=preview]').textContent).toMatch(
        /Add 2 keys/,
      );
      expect($('#odd')).toHaveFocus();
    });

    it('does not show a preview of a text that was changed meanwhile', async () => {
      let respond;
      fetch.mockReturnValue(new Promise((resolve) => (respond = resolve)));
      $('[data-giveaway-form-target=previewButton]').click();
      $('textarea').dispatchEvent(new Event('input', { bubbles: true }));
      respond({
        ok: true,
        json: () => Promise.resolve({ html: 'Add 1 key' }),
      });
      await flush();
      expect($('[data-giveaway-form-target=preview]').textContent).toBe('');
      expect($('[data-giveaway-form-target=previewButton]')).not.toHaveClass(
        'hidden',
      );
    });

    it('opens the closed part of the form that holds a wrong field', () => {
      $('input').value = 'WRONG 1';
      expect($('form').checkValidity()).toBe(false);
      expect($('details').open).toBe(true);
    });
  });

  it('asks about odd keys where there is no preview, once for every text', async () => {
    await start(`
      <form action="/raffles" data-controller="giveaway-form" data-action="giveaway-form#submit">
        <div class="hidden" tabindex="-1" data-giveaway-form-target="errors"></div>
        <textarea name="keys" data-action="giveaway-form#clearPreview"></textarea>
        <label class="hidden" data-giveaway-form-target="ask"><input type="checkbox" name="doubtful" data-giveaway-form-target="askBox"></label>
      </form>`);
    const submit = async () => {
      $('form').dispatchEvent(new Event('submit', { cancelable: true }));
      await flush();
      return fetch.mock.lastCall[1].body.get('doubtful');
    };
    fetch.mockReturnValue(answer({ errors: ['Odd'], doubtful: 'abc' }, false));
    expect(await submit()).toBeNull();
    expect($('label')).not.toHaveClass('hidden');
    expect($('input').checked).toBe(false);

    $('input').checked = true;
    $('textarea').dispatchEvent(new Event('input', { bubbles: true }));
    expect($('label')).toHaveClass('hidden');
    expect($('input').checked).toBe(false);

    await submit();
    $('input').checked = true;
    expect(await submit()).toBe('abc');
  });

  describe('bonus lines', () => {
    const row =
      '<tr><td><input name="t[][min_reputation]"></td><td><input name="t[][rerolls]"></td><td><button type="button" data-action="giveaway-tiers#remove">x</button></td></tr>';

    beforeEach(() =>
      start(`
        <div data-controller="giveaway-tiers" data-giveaway-tiers-max-value="2"
             data-giveaway-tiers-presets-value='{"none":[],"standard":[{"min_reputation":0,"rerolls":1},{"min_reputation":50,"rerolls":2}]}'>
          <select data-giveaway-tiers-target="preset" data-action="giveaway-tiers#usePreset">
            <option value=""></option><option value="none"></option><option value="standard"></option>
          </select>
          <table><tbody data-giveaway-tiers-target="body"></tbody></table>
          <p data-giveaway-tiers-target="empty"></p>
          <button id="add" type="button" data-giveaway-tiers-target="add" data-action="giveaway-tiers#add">Add</button>
          <template data-giveaway-tiers-target="template">${row}</template>
        </div>`),
    );

    const rows = () => document.querySelectorAll('tbody tr');
    const preset = (name) => {
      $('select').value = name;
      $('select').dispatchEvent(new Event('change', { bubbles: true }));
    };

    it('fills the table from a preset, up to the limit', () => {
      expect($('table')).toHaveClass('hidden');
      preset('standard');
      expect(
        [...rows()].map((r) => r.querySelectorAll('input')[0].value),
      ).toEqual(['0', '50']);
      expect($('#add').disabled).toBe(true);
      preset('none');
      expect(rows()).toHaveLength(0);
      expect($('p')).not.toHaveClass('hidden');
    });

    it('adds and removes a line', async () => {
      $('#add').click();
      expect(rows()).toHaveLength(1);
      expect($('tbody input')).toHaveFocus();
      await flush();
      $('tbody button').click();
      expect(rows()).toHaveLength(0);
    });
  });

  describe('key', () => {
    beforeEach(() =>
      start(`
        <div data-controller="giveaway-key" data-giveaway-key-url-value="/reveal">
          <code data-giveaway-key-target="code">•••• XCVB</code>
          <p data-giveaway-key-target="error"></p>
          <button id="show" data-giveaway-key-target="show" data-action="giveaway-key#show">Show</button>
          <button id="copy" class="hidden" data-giveaway-key-target="copy" data-action="giveaway-key#copy">Copy</button>
        </div>`),
    );

    it('shows the key after a request', async () => {
      fetch.mockReturnValue(answer({ code: 'QWERT-XCVB' }));
      $('#show').click();
      await flush();
      expect($('code').textContent).toBe('QWERT-XCVB');
      expect($('#show')).toHaveClass('hidden');
      expect($('#copy')).not.toHaveClass('hidden');
    });

    it('explains a refusal and allows another try', async () => {
      fetch.mockReturnValue(answer({ errors: ['Unreadable'] }, false));
      $('#show').click();
      await flush();
      expect($('p').textContent).toBe('Unreadable');
      expect($('code').textContent).toBe('•••• XCVB');
      expect($('#show').disabled).toBe(false);
    });
  });

  describe('prizes', () => {
    const row = (id, version, text) =>
      `<li id="prize-${id}" data-giveaway-prizes-target="part" data-version="${version}">
         ${text} <button>Edit</button></li>`;
    const section = (pending, rows) =>
      `<section id="giveaway-prizes" data-controller="giveaway-prizes"
                data-giveaway-prizes-pending-value="${pending}"><ul>${rows.join('')}</ul></section>
       <textarea></textarea>`;
    const page = (html) =>
      Promise.resolve({ ok: true, text: () => Promise.resolve(html) });
    // One interval, then every promise of the request.
    const tick = async () => {
      jest.advanceTimersByTime(5000);
      for (let i = 0; i < 20; i += 1) {
        await Promise.resolve(); // eslint-disable-line no-await-in-loop
      }
    };
    const open = async (html) => {
      await start(html);
      jest.useFakeTimers();
      // Start the first timer again, now on the fake clock.
      const controller = application.getControllerForElementAndIdentifier(
        $('#giveaway-prizes'),
        'giveaway-prizes',
      );
      clearTimeout(controller.timer);
      controller.schedule();
    };

    afterEach(() => jest.useRealTimers());

    it('replaces only changed rows, keeps typed text and stops when all is found', async () => {
      await open(
        section(true, [row(1, 'a', 'Tunic'), row(2, 'a', 'Steam app 5')]),
      );
      $('textarea').value = 'Hades | KEY';
      const untouched = $('#prize-1');
      fetch.mockReturnValue(
        page(section(false, [row(1, 'a', 'Tunic'), row(2, 'b', 'Celeste')])),
      );
      await tick();

      expect($('#prize-2')).toHaveTextContent('Celeste');
      expect($('#prize-1')).toBe(untouched);
      expect($('textarea').value).toBe('Hades | KEY');
      await tick();
      expect(fetch).toHaveBeenCalledTimes(1);
    });

    it('waits with a row somebody is using, and goes on after an error', async () => {
      await open(section(true, [row(1, 'a', 'Steam app 5')]));
      $('#prize-1 button').focus();
      fetch.mockRejectedValueOnce(new Error('offline'));
      fetch.mockReturnValue(page(section(false, [row(1, 'b', 'Celeste')])));
      await tick();
      await tick();
      expect(fetch).toHaveBeenCalledTimes(2);
      expect($('#prize-1')).toHaveTextContent('Steam app 5');

      $('#prize-1 button').blur();
      await tick();
      expect($('#prize-1')).toHaveTextContent('Celeste');
    });

    it('does not ask when nothing is being looked for', async () => {
      await open(section(false, [row(1, 'a', 'Tunic')]));
      await tick();
      expect(fetch).not.toHaveBeenCalled();
    });
  });
});

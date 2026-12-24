import { Controller } from '@hotwired/stimulus';

/**
 * Fork-only: the "more for higher reputation" table of a giveaway: add and
 * remove lines, or fill it from a preset.
 */
export default class GiveawayTiersController extends Controller {
  static targets = ['row', 'body', 'template', 'add', 'empty', 'preset'];
  static values = { presets: Object, max: Number };

  connect() {
    this.refresh();
  }

  add() {
    this.addRow({}).querySelector('input').focus();
    this.refresh();
  }

  remove(event) {
    event.target.closest('tr').remove();
    this.presetTarget.value = '';
    this.refresh();
    this.addTarget.focus();
  }

  usePreset() {
    const rows = this.presetsValue[this.presetTarget.value];
    if (!rows) return;

    this.bodyTarget.replaceChildren();
    rows.forEach((row) => this.addRow(row));
    this.refresh();
  }

  addRow(values) {
    const row = this.templateTarget.content.firstElementChild.cloneNode(true);
    Object.entries(values).forEach(([field, value]) => {
      row.querySelector(`input[name$="[${field}]"]`).value = value;
    });
    this.bodyTarget.append(row);
    return row;
  }

  refresh() {
    const count = this.bodyTarget.children.length;
    this.addTarget.disabled = count >= this.maxValue;
    this.emptyTarget.classList.toggle('hidden', count > 0);
    this.element.querySelector('table').classList.toggle('hidden', count === 0);
  }
}

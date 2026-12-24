/**
 * Browsers from before 2022 know Kyiv only by its old name and throw a RangeError
 * for the new one.
 */
export function kyivTimeZone() {
  try {
    new Intl.DateTimeFormat('en', { timeZone: 'Europe/Kyiv' });
    return 'Europe/Kyiv';
  } catch {
    return 'Europe/Kiev';
  }
}

/**
 * Texts of the page (views.giveaways.app). `msg` rather than `t`, so that
 * i18n-tasks doesn't take these for keys of its own.
 *
 * @returns {{ msg: Function, date: Function, time: Function, credits: Function, errorText: Function }}
 *   msg('sold_out', { title }) fills in %{title}; a text with plural forms
 *   takes the one for `count`. date(iso) is "31 December, 20:00" in Kyiv,
 *   time(ms) is "14:05:12" by the visitor's own clock,
 *   credits(250) is "250 credits".
 */
export function createMessages(strings, locale) {
  const plural = new Intl.PluralRules(locale);
  const timeZone = kyivTimeZone();

  const msg = (key, vars = {}) => {
    let text = strings[key] ?? key;
    if (typeof text === 'object') {
      text = text[plural.select(vars.count)] ?? text.other;
    }
    return text.replace(/%\{(\w+)\}/g, (match, name) => vars[name] ?? match);
  };

  const date = (iso) =>
    new Intl.DateTimeFormat(locale, {
      day: 'numeric',
      month: 'long',
      hour: '2-digit',
      minute: '2-digit',
      hourCycle: 'h23',
      timeZone,
    }).format(new Date(iso));

  const time = (ms) =>
    new Intl.DateTimeFormat(locale, {
      hour: '2-digit',
      minute: '2-digit',
      second: '2-digit',
      hourCycle: 'h23',
    }).format(new Date(ms));

  const credits = (count) => msg('credits', { count });

  const errorText = (code) =>
    msg(strings[`error_${code}`] ? `error_${code}` : 'error_generic');

  return { msg, date, time, credits, errorText };
}

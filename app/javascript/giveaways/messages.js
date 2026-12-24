const TIME_ZONE = 'Europe/Kyiv';

/**
 * Texts of the page (views.giveaways.app). `msg` rather than `t`, so that
 * i18n-tasks doesn't take these for keys of its own.
 *
 * @returns {{ msg: Function, date: Function, credits: Function, errorText: Function }}
 *   msg('sold_out', { title }) fills in %{title}; a text with plural forms
 *   takes the one for `count`. date(iso) is "31 December, 20:00" in Kyiv,
 *   credits(250) is "250 credits".
 */
export function createMessages(strings, locale) {
  const plural = new Intl.PluralRules(locale);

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
      timeZone: TIME_ZONE,
    }).format(new Date(iso));

  const credits = (count) => msg('credits', { count });

  const errorText = (code) =>
    msg(strings[`error_${code}`] ? `error_${code}` : 'error_generic');

  return { msg, date, credits, errorText };
}

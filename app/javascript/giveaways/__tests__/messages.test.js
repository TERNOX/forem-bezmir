import fs from 'fs';
import path from 'path';
import yaml from 'js-yaml';
import { createMessages } from '../messages';

const stringsOf = (locale) =>
  yaml.load(
    fs.readFileSync(
      path.resolve(
        __dirname,
        `../../../../config/locales/giveaways/${locale}.yml`,
      ),
      'utf8',
    ),
  )[locale].views.giveaways.app;

describe('giveaway messages', () => {
  it.each([
    [1, '1 перекидання', '1 гру'],
    [2, '2 перекидання', '2 гри'],
    [5, '5 перекидань', '5 ігор'],
    [11, '11 перекидань', '11 ігор'],
    [21, '21 перекидання', '21 гру'],
  ])('counts in Ukrainian: %i', (count, rerolls, games) => {
    const { msg } = createMessages(stringsOf('uk'), 'uk');
    expect(msg('rerolls', { count })).toBe(rerolls);
    expect(msg('games_to_take', { count })).toBe(games);
  });

  it('shows dates in Kyiv time', () => {
    const { date } = createMessages({}, 'uk');
    expect(date('2026-12-31T18:00:00Z')).toMatch(/^31 грудня.*20:00$/);
  });

  it('has a sentence for a code it does not know', () => {
    const { errorText } = createMessages(stringsOf('en'), 'en');
    expect(errorText('something_new')).toBe('Something went wrong. Try again.');
  });
});

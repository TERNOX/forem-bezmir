import { h } from 'preact';
import PropTypes from 'prop-types';

/**
 * One more game costs credits, and the member has too few: how many are missing
 * and where they come from. The cards come by themselves once there are enough.
 */
export const CreditsShort = ({
  price,
  missing,
  freeGames,
  waitUntil,
  titleRef,
  texts: { msg, date, credits },
  urls,
}) => (
  <section className="giveaway-section" aria-labelledby="giveaway-credits">
    <h2 id="giveaway-credits" ref={titleRef} tabIndex={-1}>
      {msg('credit_title', { credits: credits(price.cost) })}
    </h2>
    <p className="giveaway-section__lead">
      {msg('free_taken', { count: freeGames })}{' '}
      {msg('balance', { credits: credits(price.balance) })}{' '}
      <strong>{msg('credits_missing', { count: missing })}</strong>
    </p>
    <p className="giveaway-section__lead">
      {msg('credits_earn')}{' '}
      {waitUntil && msg('extra_wait_short', { date: date(waitUntil) })}
    </p>
    <p className="giveaway-section__footer">
      <a href={urls.badgesUrl}>{msg('badges_link')}</a>
      {' · '}
      <a href={urls.creditsUrl}>{msg('credits_link')}</a>
    </p>
  </section>
);

CreditsShort.propTypes = {
  price: PropTypes.object.isRequired,
  missing: PropTypes.number.isRequired,
  freeGames: PropTypes.number.isRequired,
  waitUntil: PropTypes.oneOfType([PropTypes.string, PropTypes.bool]),
  titleRef: PropTypes.object,
  texts: PropTypes.object.isRequired,
  urls: PropTypes.object.isRequired,
};

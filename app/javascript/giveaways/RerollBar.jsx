import { h } from 'preact';
import PropTypes from 'prop-types';

function rerollsText(pool, daily, othersBusy, msg) {
  if (pool.noOtherGames && !pool.busySeconds) return msg('no_other_games');
  if (pool.rerollsAllowance === 0) return msg('rerolls_zero');
  const rerolls = msg('rerolls', { count: pool.rerollsLeft });
  if (pool.rerollsLeft === 0) {
    return msg(daily ? 'rerolls_renew' : 'rerolls_none');
  }
  if (pool.rerollsLeftToday === 0) return msg('rerolls_tomorrow', { rerolls });
  if (othersBusy) return msg('others_busy');
  if (pool.rerollsLeftToday < pool.rerollsLeft) {
    return msg('rerolls_left_today', { rerolls, today: pool.rerollsLeftToday });
  }
  return msg('rerolls_left', { rerolls });
}

/**
 * Other cards instead of these, how many times more, and how to get more. othersBusy:
 * other members are choosing from all the other games; noteId: the text that says so
 * already.
 */
export const RerollBar = ({
  pool,
  daily,
  hint,
  busy,
  othersBusy,
  noteId,
  msg,
  onReroll,
}) => {
  // When the time of the others is over the button works, and the server knows better.
  const noOthers = pool.noOtherGames && (othersBusy || !pool.busySeconds);
  const possible = pool.rerollsLeftToday > 0 && !noOthers;

  return (
    <div className="giveaway-reroll">
      <button
        type="button"
        className="crayons-btn crayons-btn--secondary crayons-btn--l giveaway-reroll__button"
        // Not `disabled`: the button keeps the focus and explains itself.
        aria-disabled={!possible || Boolean(busy)}
        aria-describedby={`giveaway-rerolls${noteId ? ` ${noteId}` : ''}`}
        onClick={() => possible && !busy && onReroll()}
      >
        <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true">
          <path
            d="M4 11a8 8 0 0 1 14-4.6L20 8M20 4v4h-4M20 13a8 8 0 0 1-14 4.6L4 16m0 4v-4h4"
            fill="none"
            stroke="currentColor"
            strokeWidth="2"
            strokeLinecap="round"
            strokeLinejoin="round"
          />
        </svg>
        {msg(busy === 'reroll' ? 'rerolling' : 'reroll')}
      </button>
      <div>
        <p id="giveaway-rerolls" className="giveaway-reroll__left">
          {rerollsText(pool, daily, othersBusy && !noteId, msg)}
        </p>
        {hint && <p className="giveaway-reroll__hint">{hint}</p>}
      </div>
    </div>
  );
};

RerollBar.propTypes = {
  pool: PropTypes.object.isRequired,
  daily: PropTypes.bool,
  hint: PropTypes.string,
  busy: PropTypes.string,
  othersBusy: PropTypes.bool,
  noteId: PropTypes.string,
  msg: PropTypes.func.isRequired,
  onReroll: PropTypes.func.isRequired,
};

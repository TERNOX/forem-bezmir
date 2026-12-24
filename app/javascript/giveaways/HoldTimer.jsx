import { h } from 'preact';
import PropTypes from 'prop-types';

// From here on the bar has another colour, and screen readers are told.
const SOON = 30;

/** 161 seconds are "2:41". */
export const clock = (seconds) =>
  `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`;

/**
 * How long the cards are kept for the member. When the time is over, a warning stands
 * in the same place. The running number is not read out, only its end. quiet: the same
 * timer is on the screen twice, and the other one is read out.
 */
export const HoldTimer = ({ left, total, over, quiet, inline, msg }) => {
  const soon = !over && left <= SOON;
  return (
    <div
      className={`giveaway-hold${inline ? ' giveaway-hold--inline' : ''}${soon ? ' giveaway-hold--soon' : ''}`}
    >
      {!over && (
        <div>
          <p className="giveaway-hold__text" role="timer">
            {msg('hold_left', { time: clock(left) })}
          </p>
          <div className="giveaway-hold__bar" aria-hidden="true">
            <span
              style={{ transform: `scaleX(${Math.min(left / total, 1)})` }}
            />
          </div>
        </div>
      )}
      <div role={quiet ? undefined : 'status'}>
        {over && (
          <p className="crayons-notice crayons-notice--warning">
            {msg('hold_over')}
          </p>
        )}
        {soon && !quiet && (
          <span className="screen-reader-only">{msg('hold_soon')}</span>
        )}
      </div>
    </div>
  );
};

HoldTimer.propTypes = {
  left: PropTypes.number,
  total: PropTypes.number,
  over: PropTypes.bool,
  quiet: PropTypes.bool,
  inline: PropTypes.bool,
  msg: PropTypes.func.isRequired,
};

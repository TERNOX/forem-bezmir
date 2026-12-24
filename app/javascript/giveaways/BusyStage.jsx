import { h } from 'preact';
import PropTypes from 'prop-types';
import { clock } from './HoldTimer';
import { Invitation } from './Stage';

// "Come back in 2–3 minutes": the first game may become free earlier than after the
// whole time to choose.
const comeBack = (minutes, msg) =>
  minutes > 1
    ? msg('busy_text', {
        count: minutes,
        from: Math.ceil(minutes / 2),
        to: minutes,
      })
    : msg('busy_text_minute');

/**
 * There are games, but other members are choosing from all of them. left: seconds until
 * the first one may become free. checkedAt: the last check by hand brought nothing.
 */
export const BusyStage = ({
  minutes,
  left,
  checking,
  checkedAt,
  titleRef,
  texts: { msg, time },
  onCheck,
}) => (
  <Invitation
    title={msg('busy_title')}
    titleRef={titleRef}
    text={[comeBack(minutes, msg)]}
    busy={checking}
  >
    <p className="giveaway-stage__countdown">
      {left > 0 ? msg('busy_next', { time: clock(left) }) : msg('busy_maybe')}
    </p>
    <button
      type="button"
      className="crayons-btn crayons-btn--l"
      aria-disabled={checking}
      onClick={() => !checking && onCheck()}
    >
      {msg(checking ? 'busy_checking' : 'busy_check')}
    </button>
    <p role="status">
      {checkedAt && msg('busy_still', { time: time(checkedAt) })}
    </p>
  </Invitation>
);

BusyStage.propTypes = {
  minutes: PropTypes.number.isRequired,
  left: PropTypes.number,
  checking: PropTypes.bool.isRequired,
  checkedAt: PropTypes.number,
  titleRef: PropTypes.object,
  texts: PropTypes.object.isRequired,
  onCheck: PropTypes.func.isRequired,
};

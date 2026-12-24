import { h } from 'preact';
import PropTypes from 'prop-types';

/**
 * Three cards face down, or the ticket of a raffle with a sign on it, and under
 * them a message and maybe a button.
 */
export const Invitation = ({
  ticket,
  title,
  titleRef,
  text = [],
  over,
  button,
  busy,
  loading,
  onClick,
  children,
}) => (
  <section
    className={`giveaway-stage${over ? ' giveaway-stage--over' : ''}${busy ? ' giveaway-stage--busy' : ''}${loading ? ' giveaway-stage--loading' : ''}`}
  >
    {ticket ? (
      <div className="giveaway-stage__ticket" aria-hidden="true">
        <span>{ticket}</span>
      </div>
    ) : (
      <div className="giveaway-stage__cards" aria-hidden="true">
        <span />
        <span />
        <span />
      </div>
    )}
    <h2
      className="giveaway-stage__title"
      ref={titleRef}
      tabIndex={titleRef && -1}
    >
      {title}
    </h2>
    {text.filter(Boolean).map((line) => (
      <p key={line}>{line}</p>
    ))}
    {button && (
      <button
        type="button"
        className="crayons-btn crayons-btn--l"
        aria-disabled={Boolean(busy)}
        onClick={() => !busy && onClick()}
      >
        {button}
      </button>
    )}
    {children}
  </section>
);

Invitation.propTypes = {
  ticket: PropTypes.string,
  titleRef: PropTypes.object,
  children: PropTypes.node,
  title: PropTypes.string.isRequired,
  text: PropTypes.array,
  over: PropTypes.bool,
  button: PropTypes.oneOfType([PropTypes.string, PropTypes.bool]),
  busy: PropTypes.bool,
  // Keeps room for what comes when the answer is there.
  loading: PropTypes.bool,
  onClick: PropTypes.func,
};

// Errors that only a fresh page can help with.
const NEEDS_RELOAD = ['session', 'gone', 'not_ready'];

/** The result of the last action. Always there, so that it is read out when it changes. */
export const Notice = ({ notice, msg, onRetry }) => (
  <div role="status" className="giveaway-notice">
    {notice && (
      <div
        className={`crayons-notice crayons-notice--${notice.success ? 'success' : 'warning'}`}
      >
        <p>{notice.text}</p>
        {NEEDS_RELOAD.includes(notice.error) && (
          <button
            type="button"
            className="crayons-btn crayons-btn--secondary"
            onClick={() => window.location.reload()}
          >
            {msg('reload')}
          </button>
        )}
        {onRetry && (
          <button
            type="button"
            className="crayons-btn crayons-btn--secondary"
            onClick={onRetry}
          >
            {msg('retry')}
          </button>
        )}
      </div>
    )}
  </div>
);

Notice.propTypes = {
  notice: PropTypes.object,
  msg: PropTypes.func.isRequired,
  onRetry: PropTypes.func,
};

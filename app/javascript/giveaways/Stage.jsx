import { h } from 'preact';
import PropTypes from 'prop-types';

/** Three cards face down with a message, and maybe a button, under them. */
export const Invitation = ({
  title,
  text = [],
  over,
  button,
  busy,
  onClick,
}) => (
  <section
    className={`giveaway-stage${over ? ' giveaway-stage--over' : ''}${busy ? ' giveaway-stage--busy' : ''}`}
  >
    <div className="giveaway-stage__cards" aria-hidden="true">
      <span />
      <span />
      <span />
    </div>
    <h2 className="giveaway-stage__title">{title}</h2>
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
  </section>
);

Invitation.propTypes = {
  title: PropTypes.string.isRequired,
  text: PropTypes.array,
  over: PropTypes.bool,
  button: PropTypes.oneOfType([PropTypes.string, PropTypes.bool]),
  busy: PropTypes.bool,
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

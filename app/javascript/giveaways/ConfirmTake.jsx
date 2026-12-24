import { h } from 'preact';
import { createPortal } from 'preact/compat';
import { useCallback, useLayoutEffect, useRef } from 'preact/hooks';
import PropTypes from 'prop-types';
import { HoldTimer } from './HoldTimer';
import { Picture } from './Picture';
import { Modal } from '@crayons';

/** The last question before a game is taken: what it costs, and that it is final. */
export const ConfirmTake = ({
  card,
  cost,
  pool,
  hold,
  texts: { msg, credits },
  taking,
  onConfirm,
  onClose,
}) => {
  const moreAfter = pool.awardsAllowed - pool.awardsUsed - 1;
  let limit = msg('confirm_only');
  if (cost) {
    limit = msg('confirm_credits', {
      balance: credits(pool.credit?.balance ?? 0),
      left: credits(Math.max((pool.credit?.balance ?? 0) - cost, 0)),
    });
  } else if (moreAfter > 0) {
    limit = msg('confirm_more', {
      games: msg('games_to_take', { count: moreAfter }),
    });
  } else if (pool.credit?.left > 0) {
    limit = msg('confirm_last_free', { credits: credits(pool.credit.cost) });
  } else if (pool.awardsUsed > 0) {
    limit = msg('confirm_last');
  }
  const title = cost
    ? msg('confirm_title_paid', { title: card.title, credits: credits(cost) })
    : msg('confirm_title', { title: card.title });

  // The focus starts at the question, not at "Yes": the choice is final, and
  // Enter held a moment too long on the card must not make it.
  const titleRef = useRef(null);
  useLayoutEffect(() => titleRef.current.focus(), []);

  // The dialog stays while the game is being taken. It has to be the same
  // function, and the same `backdropDismissible`, all the time: the focus trap
  // of Modal starts anew when they change, and closes the dialog on the way.
  const takingRef = useRef(taking);
  takingRef.current = taking;
  const close = useCallback(() => {
    if (!takingRef.current) onClose();
  }, [onClose]);

  // In the body: the site's header would cover the dialog inside the page.
  return createPortal(
    <Modal
      title={title}
      prompt
      showHeader={false}
      backdropDismissible
      onClose={close}
      className="giveaway-confirm"
      focusTrapSelector=".giveaway-confirm .crayons-modal__box"
    >
      <Picture prize={card} />
      <h2 ref={titleRef} tabIndex={-1} className="giveaway-confirm__title">
        {title}
      </h2>
      {hold && <HoldTimer {...hold} inline msg={msg} />}
      <p>
        {limit} {msg('confirm_final')}
      </p>
      <p>
        {msg(card.delivery === 'manual' ? 'confirm_manual' : 'confirm_key')}
      </p>
      <div className="giveaway-confirm__actions">
        <button
          type="button"
          className="crayons-btn"
          aria-disabled={taking}
          onClick={() => !taking && onConfirm()}
        >
          {taking && msg('taking')}
          {!taking &&
            (cost
              ? msg('take_paid', { credits: credits(cost) })
              : msg('confirm_yes'))}
        </button>
        <button
          type="button"
          className="crayons-btn crayons-btn--secondary"
          aria-disabled={taking}
          onClick={close}
        >
          {msg('confirm_no')}
        </button>
      </div>
    </Modal>,
    document.body,
  );
};

ConfirmTake.propTypes = {
  card: PropTypes.object.isRequired,
  cost: PropTypes.number,
  pool: PropTypes.object.isRequired,
  // How long the game is kept for the member, see HoldTimer. Nothing: it is not.
  hold: PropTypes.object,
  texts: PropTypes.object.isRequired,
  taking: PropTypes.bool.isRequired,
  onConfirm: PropTypes.func.isRequired,
  onClose: PropTypes.func.isRequired,
};

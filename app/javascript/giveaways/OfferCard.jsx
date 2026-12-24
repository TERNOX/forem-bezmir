import { h } from 'preact';
import PropTypes from 'prop-types';
import { Picture } from './Picture';

/**
 * One of the cards to choose from. Without onTake it is only an example. price is
 * "250 credits", nothing for a free game.
 */
export const OfferCard = ({ card, msg, price, dealt, disabled, onTake }) => (
  <li
    className={`giveaway-card${dealt ? ' giveaway-card--dealt' : ''}${card.available === false ? ' giveaway-card--gone' : ''}`}
  >
    <Picture prize={card} />
    <div className="giveaway-card__body">
      <h3 className="giveaway-card__title">{card.title}</h3>
      {card.note && <p className="giveaway-card__note">{card.note}</p>}
      {card.delivery === 'manual' && (
        <p className="giveaway-card__note">{msg('manual_prize')}</p>
      )}
      {card.storeUrl && (
        <a
          className="giveaway-card__store"
          href={card.storeUrl}
          target="_blank"
          rel="noopener noreferrer"
        >
          {msg('store_link')} <span aria-hidden="true">↗</span>
          <span className="screen-reader-only">
            {`: ${card.title} (${msg('new_tab')})`}
          </span>
        </a>
      )}
      {card.available === false ? (
        <p className="giveaway-card__state">{msg('gone')}</p>
      ) : (
        onTake && (
          <button
            type="button"
            className="crayons-btn crayons-btn--l giveaway-card__take"
            aria-label={`${takeText(price, msg)}: ${card.title}`}
            aria-disabled={disabled}
            onClick={() => !disabled && onTake(card)}
          >
            {takeText(price, msg)}
          </button>
        )
      )}
    </div>
  </li>
);

const takeText = (price, msg) =>
  price ? msg('take_paid', { credits: price }) : msg('take');

OfferCard.propTypes = {
  card: PropTypes.object.isRequired,
  msg: PropTypes.func.isRequired,
  price: PropTypes.string,
  dealt: PropTypes.bool,
  disabled: PropTypes.bool,
  onTake: PropTypes.func,
};

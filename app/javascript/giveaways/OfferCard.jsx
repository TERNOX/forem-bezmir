import { h } from 'preact';
import PropTypes from 'prop-types';
import { Picture } from './Picture';

// As a letter, not as an emoji in a blue box.
const ARROW = '↗\uFE0E';

// With the word "game", or a title like "Limbo" finds everything but the game.
const googleUrl = (title, msg) =>
  `https://www.google.com/search?q=${encodeURIComponent(`${title} ${msg('google_word')}`)}`;

const OutsideLink = ({ href, text, title, msg }) => (
  <a
    className="giveaway-card__store"
    href={href}
    target="_blank"
    rel="noopener noreferrer"
  >
    {text} <span aria-hidden="true">{ARROW}</span>
    <span className="screen-reader-only">
      {`: ${title} (${msg('new_tab')})`}
    </span>
  </a>
);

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
      <div className="giveaway-card__links">
        {card.storeUrl && (
          <OutsideLink
            href={card.storeUrl}
            text={msg('store_link')}
            title={card.title}
            msg={msg}
          />
        )}
        <OutsideLink
          href={googleUrl(card.title, msg)}
          text={msg('google_link')}
          title={card.title}
          msg={msg}
        />
      </div>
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

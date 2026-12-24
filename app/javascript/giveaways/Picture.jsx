import { h } from 'preact';
import PropTypes from 'prop-types';

// The same as giveaways/_picture.html.erb. Decoration: the title stands next to it.
export const Picture = ({ prize }) => (
  <div
    className={`giveaway-picture giveaway-picture--tone-${prize.placeholderTone}`}
    aria-hidden="true"
  >
    {prize.imageUrl ? (
      <img src={prize.imageUrl} alt="" />
    ) : (
      <span className="giveaway-picture__title">{prize.title}</span>
    )}
  </div>
);

Picture.propTypes = {
  prize: PropTypes.shape({
    title: PropTypes.string.isRequired,
    imageUrl: PropTypes.string,
    placeholderTone: PropTypes.number.isRequired,
  }).isRequired,
};

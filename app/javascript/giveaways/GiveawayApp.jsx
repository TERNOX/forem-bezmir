import { h } from 'preact';
import {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
} from 'preact/hooks';
import PropTypes from 'prop-types';
import { AwardCard } from './AwardCard';
import { ConfirmTake } from './ConfirmTake';
import { createMessages } from './messages';
import { OfferCard } from './OfferCard';
import { RerollBar } from './RerollBar';
import { signIn } from './signIn';
import { Invitation, Notice } from './Stage';
import { useMemberState } from './useMemberState';

const titlesOf = (cards) => cards.map((card) => card.title).join(', ');

/**
 * Fork-only: a pool giveaway, "like in a roguelike": the member opens three
 * random games, may reroll them and takes one. The server decides everything;
 * the page shows its last answer (useMemberState).
 */
export function GiveawayApp({ payload }) {
  const { giveaway, tiers, preview, keyInEmail, myGamesUrl } = payload;
  const texts = useMemo(
    () => createMessages(payload.strings, payload.locale),
    [payload],
  );
  const { msg, date, errorText } = texts;
  const { state, loadError, busy, act, reload } = useMemberState(giveaway.url, [
    giveaway.opensAt,
    giveaway.closesAt,
  ]);
  const [notice, setNotice] = useState(null);
  // Only for screen readers: what changed on the page.
  const [announcement, setAnnouncement] = useState('');
  const [chosen, setChosen] = useState(null);
  const close = useCallback(() => setChosen(null), []);

  // Cards that come after an action are dealt with an animation; the ones that
  // were already there when the page opened are not.
  const oldCardsRef = useRef(null);
  if (state && !oldCardsRef.current) {
    oldCardsRef.current = new Set(
      (state.pool?.offer || []).map((card) => card.itemId),
    );
  }

  const offersRef = useRef(null);
  const awardsRef = useRef(null);
  const [focusOn, setFocusOn] = useState(null);
  useEffect(() => {
    if (!focusOn) return undefined;
    // After the dialog has given the focus back to its button.
    const timer = setTimeout(() => {
      const target = focusOn === 'awards' ? awardsRef : offersRef;
      (target.current || offersRef.current || awardsRef.current)?.focus();
      setFocusOn(null);
    }, 50);
    return () => clearTimeout(timer);
  }, [focusOn]);

  const failed = (error, answer, title) => {
    let text = errorText(error);
    if (error === 'sold_out') {
      text = msg(answer?.pool?.offer.length ? 'sold_out' : 'sold_out_last', {
        title,
      });
    } else if (error === 'no_other_games') {
      text = msg('no_other_games');
    } else if (error === 'extra_not_open_yet' && answer?.pool?.extraOpensAt) {
      text = msg('extra_wait', { date: date(answer.pool.extraOpensAt) });
    } else if (error === 'not_eligible' && answer?.reason) {
      // The reason itself is on the page now.
      text = msg('error_not_eligible');
    }
    setAnnouncement('');
    setNotice({ text, error });
  };

  // An action whose answer got lost may still have worked: what counts is the
  // state afterwards, not the error.
  const open = async () => {
    setNotice(null);
    const result = await act('offer');
    if (!result) return;
    if (result.error && !result.state?.pool?.started) {
      return failed(result.error, result.state);
    }
    setAnnouncement(
      msg('offer_announcement', { games: titlesOf(result.state.pool.offer) }),
    );
    setFocusOn('offers');
  };

  const reroll = async () => {
    const { rerollsUsed } = state.pool;
    setNotice(null);
    const result = await act('reroll', { rerolls_used: rerollsUsed });
    if (!result) return;
    if (result.error && !(result.state?.pool?.rerollsUsed > rerollsUsed)) {
      return failed(result.error, result.state);
    }
    setAnnouncement(
      msg('offer_announcement', { games: titlesOf(result.state.pool.offer) }),
    );
  };

  const take = async () => {
    const card = chosen;
    setNotice(null);
    const result = await act('claim', { item_id: card.itemId });
    if (!result) return;
    setChosen(null);
    const got = result.state?.awards.find(
      (award) => award.itemId === card.itemId,
    );
    if (result.error && !got) {
      failed(result.error, result.state, card.title);
      setFocusOn('offers');
      return;
    }
    setAnnouncement('');
    const text = got?.status === 'held' ? 'taken_held' : 'taken';
    setNotice({ text: msg(text, { title: card.title }), success: true });
    setFocusOn('awards');
  };

  // A card on the screen can't be taken any more: another one comes for free.
  // Asked once; if that fails, the notice offers to try again.
  const stale = Boolean(state?.eligible && state.pool?.offerStale);
  const replace = async () => {
    setAnnouncement('');
    setNotice(null);
    const result = await act('offer');
    if (!result) return;
    if (result.error) {
      failed(result.error, result.state);
      setNotice((last) => ({ ...last, retry: true }));
    } else if (result.state.pool.offer.length) {
      setNotice({
        text: msg('swapped', { games: titlesOf(result.state.pool.offer) }),
      });
    }
  };
  useEffect(() => {
    if (stale) replace();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [stale]);

  const noticeBox = (
    <Notice
      notice={
        notice ||
        (state && loadError && { text: errorText(loadError), error: loadError })
      }
      msg={msg}
      onRetry={notice?.retry ? replace : null}
    />
  );

  if (!state) {
    return (
      <Invitation
        title={loadError ? errorText(loadError) : msg('loading')}
        busy={!loadError}
        button={loadError && msg('retry')}
        onClick={reload}
      />
    );
  }

  const { awards, pool, eligible } = state;
  const canTakeMore = eligible && pool.awardsUsed < pool.awardsAllowed;
  const nextTier = tiers.find((tier) => tier.reputation > state.reputation);

  return (
    <div>
      <p className="screen-reader-only" role="status">
        {announcement}
      </p>
      {noticeBox}

      {awards.length > 0 && (
        <section className="giveaway-section" aria-labelledby="giveaway-awards">
          <h2 id="giveaway-awards" ref={awardsRef} tabIndex={-1}>
            {msg(awards.length > 1 ? 'awards_title' : 'award_title')}
          </h2>
          <ul className="giveaway-awards">
            {awards.map((award) => (
              <AwardCard key={award.id} award={award} texts={texts} />
            ))}
          </ul>
          <p className="giveaway-section__footer">
            {keyInEmail &&
              awards.some(
                (award) =>
                  award.status === 'delivered' && award.delivery === 'key',
              ) &&
              `${msg('key_email')} `}
            {eligible && !canTakeMore && `${msg('done')} `}
            {eligible &&
              !canTakeMore &&
              nextTier?.awards > pool.awardsAllowed &&
              `${msg('next_tier_games', {
                reputation: nextTier.reputation,
                games: msg('games_to_take', { count: nextTier.awards }),
              })} `}
            {/* Not through InstantClick: it may have loaded the page before. */}
            <a href={myGamesUrl} data-no-instant>
              {msg('my_games')}
            </a>
          </p>
        </section>
      )}

      {!eligible && (
        <Reason
          state={state}
          giveaway={giveaway}
          preview={preview}
          msg={msg}
          date={date}
        />
      )}

      {canTakeMore && !pool.started && (
        <Invitation
          title={msg('open_title')}
          text={[
            msg(pool.rerollsLeft > 0 ? 'allowance' : 'allowance_no_rerolls', {
              reputation: state.reputation,
              games: msg('games_to_take', {
                count: pool.awardsAllowed - pool.awardsUsed,
              }),
              rerolls: msg('rerolls', { count: pool.rerollsLeft }),
            }),
            nextTier && tierText(nextTier, msg),
          ]}
          button={msg(busy ? 'opening' : 'open_button')}
          busy={Boolean(busy)}
          onClick={open}
        />
      )}

      {canTakeMore && pool.started && (
        <section
          className="giveaway-section giveaway-offers"
          aria-labelledby="giveaway-offers"
          aria-busy={Boolean(busy)}
        >
          <h2 id="giveaway-offers" ref={offersRef} tabIndex={-1}>
            {msg(awards.length ? 'choose_more_title' : 'choose_title')}
          </h2>
          {pool.offer.length > 0 ? (
            <p className="giveaway-section__lead">
              {pool.awardsUsed > 0 && pool.extraOpensAt
                ? msg('extra_wait', { date: date(pool.extraOpensAt) })
                : msg('choose_hint', {
                    games: msg('games_to_take', {
                      count: pool.awardsAllowed - pool.awardsUsed,
                    }),
                  })}
            </p>
          ) : (
            <p className="giveaway-section__lead">{msg('nothing_left')}</p>
          )}
          <ul
            className={`giveaway-cards${busy === 'reroll' ? ' giveaway-cards--leaving' : ''}`}
          >
            {pool.offer.map((card) => (
              <OfferCard
                key={card.itemId}
                card={card}
                msg={msg}
                dealt={!oldCardsRef.current.has(card.itemId)}
                disabled={
                  Boolean(busy) ||
                  Boolean(pool.awardsUsed > 0 && pool.extraOpensAt)
                }
                onTake={setChosen}
              />
            ))}
          </ul>
          {pool.offer.length > 0 && (
            <RerollBar
              pool={pool}
              daily={giveaway.rerollsDaily}
              hint={nextTier && tierText(nextTier, msg)}
              busy={busy}
              msg={msg}
              onReroll={reroll}
            />
          )}
        </section>
      )}

      {chosen && canTakeMore && (
        <ConfirmTake
          card={chosen}
          pool={pool}
          msg={msg}
          taking={busy === 'claim'}
          onConfirm={take}
          onClose={close}
        />
      )}
    </div>
  );
}

GiveawayApp.propTypes = { payload: PropTypes.object.isRequired };

const tierText = (tier, msg) =>
  msg('next_tier', {
    reputation: tier.reputation,
    games: msg('games', { count: tier.awards }),
    rerolls: msg('rerolls', { count: tier.rerolls }),
  });

// Why the member can't take anything now, in words that say what to do.
const Reason = ({ state, giveaway, preview, msg, date }) => {
  const { reason } = state;
  if (preview) {
    return (
      <section className="giveaway-section">
        <p className="giveaway-section__lead">
          {msg(preview.length ? 'reason_preview' : 'reason_preview_empty')}
        </p>
        <ul className="giveaway-cards">
          {preview.map((card) => (
            <OfferCard key={card.itemId} card={card} msg={msg} />
          ))}
        </ul>
      </section>
    );
  }

  const text = msg(`reason_${reason}`, {
    date:
      reason === 'upcoming'
        ? date(giveaway.opensAt)
        : giveaway.accountCutoffAt && date(giveaway.accountCutoffAt),
    required: state.minReputation,
    current: state.reputation,
  });
  return (
    <Invitation
      title={text}
      over={['closed', 'cancelled', 'exhausted'].includes(reason)}
      button={reason === 'sign_in' && msg('sign_in')}
      onClick={signIn}
    />
  );
};

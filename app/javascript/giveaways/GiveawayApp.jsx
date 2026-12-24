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
import { BusyStage } from './BusyStage';
import { ConfirmTake } from './ConfirmTake';
import { CreditsShort } from './CreditsShort';
import { HoldTimer } from './HoldTimer';
import { createMessages } from './messages';
import { OfferCard } from './OfferCard';
import { RerollBar } from './RerollBar';
import { signIn } from './signIn';
import { Invitation, Notice } from './Stage';
import { useFreeGames } from './useFreeGames';
import { useMemberState } from './useMemberState';
import { useSecondsLeft } from './useSecondsLeft';
import { useVisible } from './useVisible';

const CARDS = 3;

const titlesOf = (cards) => cards.map((card) => card.title).join(', ');

// The server says how many seconds are left, because the clock here may be wrong.
const moment = (state, seconds) =>
  seconds ? state.receivedAt + seconds * 1000 : null;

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
  const { msg, date, credits, errorText } = texts;
  const { state, loadError, busy, act, reload } = useMemberState(giveaway.url, [
    giveaway.opensAt,
    giveaway.closesAt,
  ]);
  const [notice, setNotice] = useState(null);
  // Only for screen readers: what changed on the page.
  const [announcement, setAnnouncement] = useState('');
  // { card, cost }: the price is the one the member saw when pressing the button,
  // whatever comes to the page while the question is open. No cost: free.
  const [chosen, setChosen] = useState(null);
  const close = useCallback(() => setChosen(null), []);
  const visible = useVisible();
  // When the member last asked for cards by hand and there were none.
  const [checkedAt, setCheckedAt] = useState(null);

  const holdLeft = useSecondsLeft(moment(state, state?.pool?.holdSeconds));
  const freeAt = moment(state, state?.pool?.busySeconds);
  const freeIn = useSecondsLeft(freeAt);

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
    const price = answer?.pool?.credit?.left > 0 && answer.pool.credit.cost;
    if (error === 'sold_out') {
      text = msg(answer?.pool?.offer.length ? 'sold_out' : 'sold_out_last', {
        title,
      });
    } else if (error === 'on_hold') {
      text = msg(answer?.pool?.offer.length ? 'on_hold' : 'on_hold_last', {
        title,
      });
    } else if (error === 'no_other_games' || error === 'others_busy') {
      text = msg(error);
    } else if (error === 'extra_not_open_yet' && answer?.pool?.extraOpensAt) {
      text = msg('extra_wait', { date: date(answer.pool.extraOpensAt) });
    } else if (error === 'price_changed' && price) {
      text = msg('price_changed', { credits: credits(price) });
    } else if (error === 'limit_reached' && price) {
      // Asked for a free game after the last one was taken in another tab.
      text = msg('free_used_up', { credits: credits(price) });
    } else if (error === 'not_eligible' && answer?.reason) {
      // The reason itself is on the page now.
      text = msg('error_not_eligible');
    }
    setAnnouncement('');
    setNotice({ text, error });
  };

  // Without cards there is a title that says why, and it gets the focus.
  const announceCards = (cards) =>
    setAnnouncement(
      cards.length ? msg('offer_announcement', { games: titlesOf(cards) }) : '',
    );

  // An action whose answer got lost may still have worked: what counts is the
  // state afterwards, not the error.
  const open = async () => {
    setNotice(null);
    const result = await act('offer');
    if (!result) return;
    if (result.error && !result.state?.pool?.started) {
      return failed(result.error, result.state);
    }
    announceCards(result.state.pool.offer);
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
    announceCards(result.state.pool.offer);
  };

  const take = async () => {
    const { card, cost } = chosen;
    setNotice(null);
    const result = await act('claim', {
      item_id: card.itemId,
      ...(cost && { pay_with_credits: true, expected_cost: cost }),
    });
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
    const balance = result.state.pool?.credit?.balance;
    const paid = got?.paidCredits > 0 && balance !== undefined;
    const text = got?.status === 'held' ? 'taken_held' : 'taken';
    setNotice({
      text: msg(paid ? `${text}_paid` : text, {
        title: card.title,
        ...(paid && {
          credits: credits(got.paidCredits),
          balance: credits(balance),
        }),
      }),
      success: true,
    });
    setFocusOn('awards');
  };

  // A card on the screen can't be taken any more: another one comes for free. Or there
  // is a game for an empty place, or the time to choose can start.
  // Asked once; if that fails, the notice offers to try again. Not in a background tab:
  // the games would be kept for somebody who isn't here.
  const price = priceOf(state);
  // Too few credits for the next game: no cards, but what is missing.
  const missing = price ? Math.max(price.cost - price.balance, 0) : 0;
  const stale = Boolean(state?.eligible && state.pool?.offerStale && !missing);
  const replace = async ({ byHand = false } = {}) => {
    const before = state.pool.offer;
    // The button that has the focus may go away with its screen.
    const focused = offersRef.current
      ?.closest('section')
      ?.contains(document.activeElement);
    setAnnouncement('');
    setNotice(null);
    setCheckedAt(null);
    const result = await act('offer');
    if (!result) return;
    if (result.error) {
      failed(result.error, result.state);
      setNotice((last) => ({ ...last, retry: true }));
      return;
    }
    const cards = result.state.pool.offer;
    if (!cards.length) {
      if (byHand) setCheckedAt(Date.now());
    } else if (!before.length) {
      announceCards(cards);
      if (byHand || focused) setFocusOn('offers');
    } else {
      const has = (list, card) =>
        list.some((one) => one.itemId === card.itemId);
      const added = cards.filter((card) => !has(before, card));
      if (before.some((card) => !has(cards, card))) {
        setNotice({ text: msg('swapped', { games: titlesOf(cards) }) });
      } else if (added.length) {
        setNotice({ text: msg('added', { games: titlesOf(added) }) });
      }
    }
  };
  const asking = stale && visible;
  useEffect(() => {
    if (asking) replace();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [asking]);

  // Other members are choosing from the games that are missing here.
  const othersBusy = Boolean(state?.eligible && freeAt);
  const cardsCount = state?.pool?.offer.length ?? 0;
  const noCards = Boolean(state?.pool?.started) && !cardsCount;
  const cardsMissing = othersBusy && cardsCount < CARDS && holdLeft > 0;
  useFreeGames({
    // With cards only while they are kept: otherwise a forgotten page would get new
    // ones, and more time for them, again and again.
    watching:
      visible && !busy && !chosen && othersBusy && (noCards || cardsMissing),
    freeAt: noCards ? freeAt : null,
    due: freeIn === 0,
    reload,
    ask: replace,
  });

  const noticeBox = (
    <Notice
      notice={
        notice ||
        (state && loadError && { text: errorText(loadError), error: loadError })
      }
      msg={msg}
      onRetry={notice?.retry ? () => replace() : null}
    />
  );

  if (!state) {
    return (
      <Invitation
        title={loadError ? errorText(loadError) : msg('loading')}
        busy={!loadError}
        loading
        button={loadError && msg('retry')}
        onClick={reload}
      />
    );
  }

  const { awards, pool, eligible } = state;
  const freeLeft = eligible ? pool.awardsAllowed - pool.awardsUsed : 0;
  const canTakeMore = freeLeft > 0 || Boolean(price);
  const nextTier = tiers.find((tier) => tier.reputation > state.reputation);
  // Also between "a game is free" and the answer with the cards.
  const waiting = eligible && noCards && (othersBusy || pool.offerStale);
  const nothingLeft = noCards && !waiting;
  // Second and later games wait, so that everybody gets a first pick.
  const waitUntil = awards.length > 0 && pool?.extraOpensAt;
  const short = missing > 0 && !nothingLeft;
  const holdOver = Boolean(pool?.holdOver) || holdLeft === 0;
  const hold = !waitUntil &&
    cardsCount > 0 &&
    (holdOver || holdLeft > 0) && {
      left: holdLeft,
      total: giveaway.holdMinutes * 60,
      over: holdOver,
    };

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
              freeLeft <= 0 &&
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

      {short && (
        <CreditsShort
          price={price}
          missing={missing}
          freeGames={pool.awardsAllowed}
          waitUntil={waitUntil}
          titleRef={offersRef}
          texts={texts}
          urls={payload}
        />
      )}

      {canTakeMore && !short && !pool.started && (
        <Invitation
          title={msg('open_title')}
          text={
            price
              ? [msg('credit_title', { credits: credits(price.cost) })]
              : [
                  msg(
                    pool.rerollsLeft > 0 ? 'allowance' : 'allowance_no_rerolls',
                    {
                      reputation: state.reputation,
                      games: msg('games_to_take', { count: freeLeft }),
                      rerolls: msg('rerolls', { count: pool.rerollsLeft }),
                    },
                  ),
                  nextTier && tierText(nextTier, msg),
                ]
          }
          button={msg(busy ? 'opening' : 'open_button')}
          busy={Boolean(busy)}
          onClick={open}
        />
      )}

      {canTakeMore && !short && waiting && (
        <BusyStage
          minutes={giveaway.holdMinutes}
          left={freeIn}
          checking={busy === 'offer'}
          checkedAt={checkedAt}
          titleRef={offersRef}
          texts={texts}
          onCheck={() => replace({ byHand: true })}
        />
      )}

      {canTakeMore && !short && pool.started && !waiting && (
        <section
          className="giveaway-section giveaway-offers"
          aria-labelledby="giveaway-offers"
          aria-busy={Boolean(busy)}
        >
          <h2 id="giveaway-offers" ref={offersRef} tabIndex={-1}>
            {price && !nothingLeft
              ? msg('credit_title', { credits: credits(price.cost) })
              : msg(awards.length ? 'choose_more_title' : 'choose_title')}
          </h2>
          {pool.offer.length > 0 ? (
            <p className="giveaway-section__lead">
              {price &&
                `${msg('free_taken', { count: pool.awardsAllowed })} ${msg('balance', { credits: credits(price.balance) })} `}
              {waitUntil && msg('extra_wait', { date: date(waitUntil) })}
              {!waitUntil &&
                !price &&
                msg('choose_hint', {
                  games: msg('games_to_take', { count: freeLeft }),
                })}
              {!waitUntil &&
                price?.left > 1 &&
                msg('credit_more', {
                  games: msg('games_to_take', { count: price.left }),
                })}
            </p>
          ) : (
            <p className="giveaway-section__lead">{msg('nothing_left')}</p>
          )}
          {hold && <HoldTimer {...hold} quiet={Boolean(chosen)} msg={msg} />}
          <ul
            className={`giveaway-cards${busy === 'reroll' ? ' giveaway-cards--leaving' : ''}`}
          >
            {pool.offer.map((card) => (
              <OfferCard
                key={card.itemId}
                card={card}
                msg={msg}
                price={price && credits(price.cost)}
                dealt={!oldCardsRef.current.has(card.itemId)}
                disabled={Boolean(busy) || Boolean(waitUntil)}
                onTake={(taken) =>
                  setChosen({ card: taken, cost: price?.cost })
                }
              />
            ))}
          </ul>
          {cardsMissing && (
            <p id="giveaway-missing" className="giveaway-section__footer">
              {msg('offer_short')}
            </p>
          )}
          {pool.offer.length > 0 && (
            <RerollBar
              pool={pool}
              daily={giveaway.rerollsDaily}
              // With a prize already taken, the line under it says what a higher
              // reputation gives.
              hint={!price && nextTier && tierText(nextTier, msg)}
              busy={busy}
              othersBusy={othersBusy && freeIn > 0}
              noteId={cardsMissing ? 'giveaway-missing' : undefined}
              msg={msg}
              onReroll={reroll}
            />
          )}
        </section>
      )}

      {chosen && canTakeMore && (
        <ConfirmTake
          card={chosen.card}
          cost={chosen.cost}
          pool={pool}
          hold={hold || null}
          texts={texts}
          taking={busy === 'claim'}
          onConfirm={take}
          onClose={close}
        />
      )}
    </div>
  );
}

GiveawayApp.propTypes = { payload: PropTypes.object.isRequired };

// The price of the next game with the member's balance; null while a free one is
// left, when nothing is sold and when they have bought all they can.
const priceOf = (state) => {
  const { eligible, pool } = state || {};
  if (!eligible || pool.awardsUsed < pool.awardsAllowed) return null;
  return pool.credit?.left > 0 ? pool.credit : null;
};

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

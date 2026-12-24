import { h } from 'preact';
import { useEffect, useMemo, useRef, useState } from 'preact/hooks';
import PropTypes from 'prop-types';
import { AwardCard } from './AwardCard';
import { createMessages } from './messages';
import { signIn } from './signIn';
import { Invitation, Notice } from './Stage';
import { useMemberState } from './useMemberState';

// A double click on "Take part" must not end on "Leave", which appears in its place.
const DOUBLE_CLICK = 1000;

/**
 * Fork-only: a raffle. The member enters or leaves, the site draws the winners
 * after the closing time, and the page shows them by itself (useMemberState asks
 * again while the draw is awaited).
 */
export function RaffleApp({ payload }) {
  const { giveaway, preview, keyInEmail, myGamesUrl, strings } = payload;
  const texts = useMemo(
    () => createMessages(strings, payload.locale),
    [strings, payload.locale],
  );
  const { msg, date, errorText } = texts;
  const { state, loadError, busy, act, reload } = useMemberState(giveaway.url, [
    giveaway.opensAt,
    giveaway.closesAt,
  ]);
  const [notice, setNotice] = useState(null);
  const enteredAtRef = useRef(0);
  const titleRef = useRef(null);
  const [focusTitle, setFocusTitle] = useState(false);
  useEffect(() => {
    if (!focusTitle) return;
    // The button that was pressed is gone.
    titleRef.current?.focus();
    setFocusTitle(false);
  }, [focusTitle]);

  // Only for screen readers: the winners were drawn while the page was open.
  const [announcement, setAnnouncement] = useState('');
  const lastPhaseRef = useRef(null);
  const phase = state?.phase;
  const result = state?.raffle.result;
  useEffect(() => {
    const before = lastPhaseRef.current;
    if (phase === 'drawn' && before && before !== 'drawn') {
      setAnnouncement(
        msg(
          { won: 'raffle_won', lost: 'raffle_lost' }[result] || 'raffle_over',
        ),
      );
    }
    lastPhaseRef.current = phase;
  }, [phase, result, msg]);

  // Some texts are about cards and picking; a raffle has its own instead.
  const own = (key) => (strings[`raffle_${key}`] ? `raffle_${key}` : key);

  // An action whose answer got lost may still have worked: what counts is the state
  // afterwards, not the error.
  const change = async (method) => {
    setNotice(null);
    const enter = method === 'POST';
    const answer = await act('entry', undefined, method);
    if (!answer) return;
    if (answer.state?.raffle.entered === enter) {
      if (enter) enteredAtRef.current = Date.now();
      setNotice({
        text: msg(enter ? 'raffle_entered_notice' : 'raffle_left_notice'),
        success: true,
      });
      setFocusTitle(true);
      return;
    }
    const { error } = answer;
    const key = own(`error_${error}`);
    setNotice({ text: strings[key] ? msg(key) : errorText(error), error });
  };
  const enter = () => change('POST');
  const leave = () =>
    Date.now() - enteredAtRef.current > DOUBLE_CLICK && change('DELETE');

  if (!state) {
    return (
      <Invitation
        ticket="?"
        title={loadError ? errorText(loadError) : msg('loading')}
        busy={!loadError}
        button={loadError && msg('retry')}
        onClick={reload}
      />
    );
  }

  const { awards, raffle } = state;
  return (
    <div>
      <p className="screen-reader-only" role="status">
        {announcement}
      </p>
      <Notice
        notice={
          notice ||
          (loadError && { text: errorText(loadError), error: loadError })
        }
        msg={msg}
      />

      {awards.length > 0 && (
        <section className="giveaway-section" aria-labelledby="giveaway-awards">
          <h2 id="giveaway-awards">
            {msg(result === 'won' ? 'raffle_won' : 'raffle_prize')}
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
            {phase === 'open' && `${msg('raffle_open_again')} `}
            <MyGamesLink url={myGamesUrl} msg={msg} />
          </p>
        </section>
      )}

      <Stage
        state={state}
        giveaway={giveaway}
        preview={preview}
        own={own}
        msg={msg}
        date={date}
        busy={Boolean(busy)}
        titleRef={titleRef}
        myGamesUrl={myGamesUrl}
        onEnter={enter}
        onLeave={leave}
      />

      {raffle.winners.length > 0 && (
        <section
          className="giveaway-section"
          aria-labelledby="giveaway-winners"
        >
          <h2 id="giveaway-winners">{msg('raffle_winners')}</h2>
          <ul className="giveaway-winners">
            {raffle.winners.map((winner) => (
              <li key={`${winner.path} ${winner.title}`}>
                <a href={winner.path}>{`@${winner.username}`}</a>{' '}
                <span>{winner.title}</span>
              </li>
            ))}
          </ul>
          {raffle.winnersMore > 0 && (
            <p className="giveaway-section__footer">
              {msg('raffle_winners_more', { count: raffle.winnersMore })}
            </p>
          )}
        </section>
      )}
    </div>
  );
}

RaffleApp.propTypes = { payload: PropTypes.object.isRequired };

/* Not through InstantClick: it may have loaded the page before. */
const MyGamesLink = ({ url, msg }) => (
  <a href={url} data-no-instant>
    {msg('my_games')}
  </a>
);

// Where the raffle stands and what the member can do now.
const Stage = ({
  state,
  giveaway,
  preview,
  own,
  msg,
  date,
  busy,
  titleRef,
  myGamesUrl,
  onEnter,
  onLeave,
}) => {
  const { phase, reason, eligible, raffle, awards } = state;
  const { entered, result } = raffle;
  const entrants = msg('raffle_entrants', { count: raffle.entrantsCount });
  const drawTime =
    raffle.closesAt && msg('raffle_draw_at', { date: date(raffle.closesAt) });

  if (preview) return <Invitation ticket="?" title={msg('raffle_preview')} />;
  if (result === 'taken_back') {
    return (
      <Invitation ticket="?" title={msg('raffle_taken_back')} over>
        <p>
          <MyGamesLink url={myGamesUrl} msg={msg} />
        </p>
      </Invitation>
    );
  }
  // The prize is above, and there is nothing more to do.
  if (awards.length > 0) return null;

  if (phase === 'drawing') {
    return (
      <Invitation
        ticket={entered ? '✓' : '?'}
        title={msg('raffle_drawing')}
        text={[
          entered && msg('raffle_you_are_in'),
          msg('raffle_drawing_text'),
          entrants,
        ]}
        busy
      />
    );
  }
  if (phase === 'drawn') {
    const lost = result === 'lost';
    return (
      <Invitation
        ticket="★"
        title={msg(lost ? 'raffle_lost' : 'raffle_over')}
        text={[lost && msg('raffle_lost_text'), entrants]}
        over
      />
    );
  }

  const why =
    reason &&
    msg(own(`reason_${reason}`), {
      date:
        reason === 'upcoming'
          ? date(raffle.opensAt)
          : giveaway.accountCutoffAt && date(giveaway.accountCutoffAt),
      required: state.minReputation,
      current: state.reputation,
    });
  if (phase !== 'open') {
    return (
      <Invitation
        ticket="?"
        title={why}
        text={[phase === 'upcoming' && drawTime]}
        over={phase !== 'upcoming'}
      />
    );
  }

  const facts = [drawTime, entrants];
  if (entered) {
    return (
      <Invitation
        ticket="✓"
        title={msg('raffle_you_are_in')}
        titleRef={titleRef}
        text={eligible ? facts : [why, msg('raffle_not_now')]}
      >
        <button
          type="button"
          className="crayons-btn crayons-btn--ghost"
          aria-disabled={busy}
          onClick={() => !busy && onLeave()}
        >
          {msg(busy ? 'raffle_leaving' : 'raffle_leave')}
        </button>
      </Invitation>
    );
  }
  const visitor = reason === 'sign_in';
  return (
    <Invitation
      ticket="?"
      title={eligible ? msg('raffle_invitation') : why}
      titleRef={titleRef}
      text={facts}
      busy={busy}
      button={
        (eligible && msg(busy ? 'raffle_entering' : 'raffle_enter')) ||
        (visitor && msg('sign_in'))
      }
      onClick={eligible ? onEnter : signIn}
    />
  );
};

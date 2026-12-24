import { h } from 'preact';
import { useCallback, useEffect, useMemo, useState } from 'preact/hooks';
import PropTypes from 'prop-types';
import { send } from './api';
import { AwardCard } from './AwardCard';
import { createMessages } from './messages';
import { signIn } from './signIn';
import { Invitation } from './Stage';

/** Fork-only: everything the member got in giveaways, newest first. */
export function MyGames({ payload }) {
  const texts = useMemo(
    () => createMessages(payload.strings, payload.locale),
    [payload],
  );
  const { msg, errorText } = texts;
  const [answer, setAnswer] = useState(null);

  const load = useCallback(async () => {
    setAnswer(null);
    setAnswer(await send(payload.url));
  }, [payload.url]);
  useEffect(() => {
    load();
  }, [load]);

  if (!answer) return <Invitation title={msg('loading')} busy loading />;
  if (answer.error) {
    return (
      <Invitation
        title={errorText(answer.error)}
        button={msg('retry')}
        onClick={load}
      />
    );
  }

  const { signedIn, awards } = answer.data;
  if (!signedIn) {
    return (
      <Invitation
        title={msg('mine_sign_in')}
        button={msg('sign_in')}
        onClick={signIn}
      />
    );
  }
  if (!awards.length) return <Invitation title={msg('mine_empty')} over />;

  return (
    <ul className="giveaway-awards">
      {awards.map((award) => (
        <AwardCard key={award.id} award={award} texts={texts} />
      ))}
    </ul>
  );
}

MyGames.propTypes = { payload: PropTypes.object.isRequired };

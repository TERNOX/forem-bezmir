import { h, Fragment } from 'preact';
import { useEffect, useRef, useState } from 'preact/hooks';
import PropTypes from 'prop-types';
import { send } from './api';
import { Picture } from './Picture';

const PLATFORMS = {
  gog: 'GOG',
  epic: 'Epic Games Store',
  xbox: 'Xbox',
  playstation: 'PlayStation',
  switch: 'Nintendo eShop',
};

// The key, or what the organizer wrote about a gift, exists only here, in
// memory, after the member asked for it.
const SecretBox = ({ award, texts: { msg, errorText } }) => {
  const kind = award.delivery === 'manual' ? 'message' : 'key';
  const [secret, setSecret] = useState(null);
  const [loading, setLoading] = useState(false);
  const [status, setStatus] = useState(null);
  const codeRef = useRef(null);

  useEffect(() => {
    if (secret) codeRef.current?.focus();
  }, [secret]);

  const show = async () => {
    if (loading) return;
    setLoading(true);
    setStatus(null);
    const { data, error } = await send(`/giveaways/awards/${award.id}/reveal`, {
      method: 'POST',
    });
    setLoading(false);
    if (error) setStatus({ error: true, text: errorText(error) });
    else setSecret(data);
  };

  const copy = async () => {
    try {
      await navigator.clipboard.writeText(secret.code);
      setStatus({ text: msg(`${kind}_copied`) });
    } catch (_) {
      window.getSelection()?.selectAllChildren(codeRef.current);
      setStatus({ error: true, text: msg('copy_failed') });
    }
  };

  // The address with the key is not in the link: analytics scripts report the
  // links people click.
  const activate = (event) => {
    event.preventDefault();
    window.open(secret.activateUrl, '_blank', 'noopener,noreferrer');
  };

  return (
    <Fragment>
      {secret ? (
        <div className={`giveaway-key giveaway-key--${kind}`}>
          <code
            ref={codeRef}
            tabIndex={-1}
            role="group"
            aria-label={`${msg(`${kind}_label`, { title: award.title })}: ${secret.code}`}
          >
            {secret.code}
          </code>
          <button
            type="button"
            className="crayons-btn crayons-btn--secondary"
            onClick={copy}
          >
            {msg('copy_key')}
          </button>
          {secret.activateUrl && (
            <a
              className="crayons-btn"
              href={secret.activateUrl.split('?')[0]}
              target="_blank"
              rel="noopener noreferrer"
              onClick={activate}
            >
              {msg('activate_steam')}
              <span className="screen-reader-only">{` (${msg('new_tab')})`}</span>
            </a>
          )}
          {kind === 'key' && PLATFORMS[award.platform] && (
            <p className="giveaway-award__hint">
              {msg('activate_elsewhere', {
                platform: PLATFORMS[award.platform],
              })}
            </p>
          )}
        </div>
      ) : (
        <button
          type="button"
          className="crayons-btn"
          aria-label={`${msg(loading ? `showing_${kind}` : `show_${kind}`)}: ${award.title}`}
          aria-disabled={loading}
          onClick={show}
        >
          {msg(loading ? `showing_${kind}` : `show_${kind}`)}
        </button>
      )}
      <Status status={status} />
    </Fragment>
  );
};

// Always there, so that screen readers notice the text when it comes.
const Status = ({ status }) => (
  <p
    role="status"
    className={`giveaway-award__status${status?.error ? ' giveaway-award__status--error' : ''}`}
  >
    {status?.text}
  </p>
);

// What the member wants to tell about a prize that somebody has to send.
const NoteForm = ({ award, texts: { msg, errorText } }) => {
  const [note, setNote] = useState(award.winnerNote || '');
  const [saving, setSaving] = useState(false);
  const [status, setStatus] = useState(null);
  const id = `giveaway-note-${award.id}`;

  const save = async (event) => {
    event.preventDefault();
    if (saving) return;
    setSaving(true);
    setStatus(null);
    const { error } = await send(`/giveaways/awards/${award.id}`, {
      method: 'PATCH',
      body: { winner_note: note },
    });
    setSaving(false);
    setStatus({
      error: Boolean(error),
      text: error ? errorText(error) : msg('note_saved'),
    });
  };

  return (
    <form className="giveaway-note" onSubmit={save}>
      <label htmlFor={id}>{award.winnerPrompt || msg('note_label')}</label>
      <p id={`${id}-hint`} className="giveaway-award__hint">
        {msg('note_private')}
      </p>
      <textarea
        id={id}
        aria-describedby={`${id}-hint`}
        className="crayons-textfield"
        rows={2}
        maxLength={500}
        value={note}
        onInput={(event) => {
          setNote(event.currentTarget.value);
          setStatus(null);
        }}
      />
      <button
        type="submit"
        className="crayons-btn crayons-btn--secondary"
        aria-disabled={saving}
      >
        {msg(saving ? 'note_saving' : 'note_save')}
      </button>
      <Status status={status} />
    </form>
  );
};

/** A prize the member has: its key, or what is happening with it. */
export const AwardCard = ({ award, texts }) => {
  const { msg, date, credits } = texts;
  const delivered = award.status === 'delivered';
  const hasKey = delivered && award.delivery !== 'manual';
  let status = `status_${award.status}`;
  if (delivered) {
    status = award.hasMessage ? 'status_sent_message' : 'status_sent';
  }

  return (
    <li className={`giveaway-award giveaway-award--${award.status}`}>
      <Picture prize={award} />
      <div className="giveaway-award__body">
        <h3 className="giveaway-award__title">{award.title}</h3>
        {award.giveawayTitle && (
          <p className="giveaway-award__hint">
            {`${msg('from_giveaway')}: `}
            {award.giveawayUrl ? (
              <a href={award.giveawayUrl}>{award.giveawayTitle}</a>
            ) : (
              award.giveawayTitle
            )}
            {`, ${date(award.takenAt)}`}
          </p>
        )}
        {award.paidCredits > 0 && (
          <p className="giveaway-award__hint">
            {msg('paid', { credits: credits(award.paidCredits) })}
          </p>
        )}
        {!hasKey && <p>{msg(status)}</p>}
        {award.status === 'revoked' && award.revokeReason && (
          <p>{msg('revoke_reason', { reason: award.revokeReason })}</p>
        )}
        {award.creditsReturned && (
          <p>
            {msg('credits_returned', { credits: credits(award.paidCredits) })}
          </p>
        )}
        {(hasKey || (delivered && award.hasMessage)) && (
          <SecretBox award={award} texts={texts} />
        )}
        {award.status === 'pending' && <NoteForm award={award} texts={texts} />}
      </div>
    </li>
  );
};

AwardCard.propTypes = {
  award: PropTypes.object.isRequired,
  texts: PropTypes.object.isRequired,
};

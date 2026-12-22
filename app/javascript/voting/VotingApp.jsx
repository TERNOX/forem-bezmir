import { h, Fragment } from 'preact';
import { useEffect, useRef, useState } from 'preact/hooks';
import PropTypes from 'prop-types';
import { NomineeCard } from './NomineeCard';
import {
  emptySelection,
  fromBallot,
  interpolate,
  isAnswered,
  isSingleChoice,
  pickCount,
  pruneSelections,
  sameSelections,
  setOther,
  toggleNominee,
  toPayload,
} from './selection';
import { request } from '@utilities/http';
import {
  clearReturnAfterSignup,
  readReturnAfterSignup,
  rememberReturnAfterSignup,
} from '@utilities/returnAfterSignup';

const draftKey = (slug) => `voting-draft:${slug}`;
const returnSource = (slug) => `voting:${slug}`;

function readDraft(slug) {
  try {
    const raw = window.localStorage.getItem(draftKey(slug));
    return raw ? JSON.parse(raw) : null;
  } catch (_) {
    return null;
  }
}

function writeDraft(slug, selections) {
  try {
    window.localStorage.setItem(draftKey(slug), JSON.stringify(selections));
  } catch (_) {
    // Private mode / storage full: the draft is a convenience only.
  }
}

function clearDraft(slug) {
  try {
    window.localStorage.removeItem(draftKey(slug));
  } catch (_) {
    // ignore
  }
}

// Requests racing right after sign-in (or a sign-in in another tab) can leave
// the session without the token in the page's csrf meta tag, and every PUT
// then gets 422 until a reload. Ask the server for the current token and put
// it in the meta tag so later requests on the page work too.
async function refreshCsrfToken() {
  const response = await request('/async_info/base_data', { method: 'GET' });
  const { token } = await response.json();
  if (!token) throw new Error('No CSRF token in base_data');
  document
    .querySelector("meta[name='csrf-token']")
    ?.setAttribute('content', token);
  return token;
}

// Sends a JSON request; a 422 without `errors` is a rejected CSRF token, not
// a bad request: retried once with a fresh one.
async function sendWithFreshToken(url, options) {
  let response = await request(url, options);
  let data = await response.json();
  if (response.status === 422 && !data.errors) {
    response = await request(url, {
      ...options,
      csrfToken: await refreshCsrfToken(),
    });
    data = await response.json();
  }
  return { response, data };
}

/**
 * Fork-only: the community voting app ("Гра року"). One nomination per step,
 * a clickable list of all nominations underneath, a summary step, then submit.
 * Guests can click through; their picks are kept locally until they sign in.
 */
export function VotingApp({ voting, categories, results, strings, signInUrl }) {
  const msg = (key, vars) => interpolate(strings[key] ?? key, vars);
  const summaryStep = categories.length;
  const rootRef = useRef(null);

  const readOnly = !(voting.status === 'open' || voting.status === 'draft');

  const [loading, setLoading] = useState(true);
  // The layout already knows whether someone is signed in, so the guest hint
  // renders straight away instead of popping in (and shifting the page) later.
  const [account, setAccount] = useState({
    signedIn: document.body?.dataset.userStatus === 'logged-in',
    eligible: false,
    reason: null,
  });
  // A local draft is available synchronously; picks made before the ballot
  // request finishes must not be overwritten by its response.
  const [selections, setSelections] = useState(() =>
    pruneSelections(!readOnly && readDraft(voting.slug), categories),
  );
  const touchedRef = useRef(false);
  // Set once the visitor moves between steps, so the ballot response doesn't
  // move them again.
  const movedRef = useRef(false);
  const [savedSelections, setSavedSelections] = useState({});
  const [submittedAt, setSubmittedAt] = useState(null);
  const [shareUrl, setShareUrl] = useState(null);
  const [step, setStep] = useState(0);
  const [view, setView] = useState(
    voting.status === 'closed' && results ? 'results' : 'vote',
  );
  const [saving, setSaving] = useState(false);
  const [errors, setErrors] = useState({});
  const [flash, setFlash] = useState(null);
  const [updatedVote, setUpdatedVote] = useState(false);
  // Whether the member's picks show on their profile (only while the voting
  // has that block on). A ballot that was never sent starts with it on.
  const profileBlock = Boolean(voting.profileBlockUntilText);
  const [showOnProfile, setShowOnProfile] = useState(true);
  const [visibilitySaving, setVisibilitySaving] = useState(false);
  const [visibilityError, setVisibilityError] = useState(false);
  // The hash the page was opened with (a shared link to one nomination's
  // results). Followed once, the first time the results show; coming back to
  // them later starts at the top.
  const landingHashRef = useRef(window.location.hash);
  const takeLandingHash = () => {
    const hash = landingHashRef.current;
    landingHashRef.current = null;
    return hash;
  };

  useEffect(() => {
    let cancelled = false;
    request(voting.ballotUrl, { method: 'GET' })
      .then((response) => response.json())
      .then((data) => {
        if (cancelled) return;
        const server = pruneSelections(fromBallot(data.ballot), categories);
        const draft = readDraft(voting.slug);
        setAccount({
          signedIn: data.signedIn,
          eligible: data.eligible,
          reason: data.reason,
        });
        setSavedSelections(server);
        setSubmittedAt(data.ballot?.submittedAt || null);
        if (data.ballot?.submittedAt) {
          setShowOnProfile(Boolean(data.ballot.showOnProfile));
        }
        setShareUrl(data.shareUrl || null);
        const prunedDraft =
          draft && !readOnly && pruneSelections(draft, categories);
        if (!touchedRef.current) {
          setSelections(prunedDraft || server);
        }
        if (data.signedIn) {
          // Back from signing up (or in) mid-ballot: open on the summary, where
          // the send button is, instead of the first nomination. The marker
          // stays until the vote is sent (or it expires): a member who reloads
          // here before onboarding is sent on to /onboarding, which needs it
          // to bring them back.
          const marker = readReturnAfterSignup();
          const returning = marker?.source === returnSource(voting.slug);
          if (returning && data.ballot?.submittedAt) clearReturnAfterSignup();
          if (
            returning &&
            !readOnly &&
            !data.ballot?.submittedAt &&
            !touchedRef.current &&
            !movedRef.current &&
            categories.some((c) => isAnswered(prunedDraft?.[c.id]))
          ) {
            setStep(categories.length);
          }
        }
      })
      .catch(() => {})
      .finally(() => !cancelled && setLoading(false));
    return () => {
      cancelled = true;
    };
  }, [voting.ballotUrl, voting.slug, readOnly, categories]);

  const answeredCount = categories.filter((c) =>
    isAnswered(selections[c.id]),
  ).length;
  const dirty = !sameSelections(selections, savedSelections);
  const missingRequired = categories.filter(
    (c) => c.required && !isAnswered(selections[c.id]),
  );

  // A guest who signs up from here comes back after onboarding (see
  // Onboarding#nextSlide), even via the site header's sign-up button.
  const rememberReturn = () =>
    rememberReturnAfterSignup(
      window.location.pathname,
      returnSource(voting.slug),
    );

  const scrollToApp = () => {
    rootRef.current?.scrollIntoView({ behavior: 'smooth', block: 'start' });
  };

  const goTo = (index) => {
    movedRef.current = true;
    setStep(Math.max(0, Math.min(summaryStep, index)));
    setFlash(null);
    scrollToApp();
  };

  const updateSelection = (category, nextSelection) => {
    touchedRef.current = true;
    const next = { ...selections, [category.id]: nextSelection };
    setSelections(next);
    setErrors((prev) => {
      const copy = { ...prev };
      delete copy[category.id];
      delete copy.base;
      return copy;
    });
    setFlash(null);
    if (!readOnly) {
      writeDraft(voting.slug, next);
      if (!account.signedIn) rememberReturn();
    }
  };

  const onToggle = (category, nomineeId) => {
    const { selection, limitReached } = toggleNominee(
      category,
      selections[category.id],
      nomineeId,
    );
    if (limitReached) {
      setFlash(msg('limit_reached', { count: category.maxChoices }));
      return;
    }
    updateSelection(category, selection);
  };

  const submit = async () => {
    if (!account.signedIn) {
      writeDraft(voting.slug, selections);
      if (!readOnly) rememberReturn();
      if (typeof window.showLoginModal === 'function') {
        window.showLoginModal({ referring_source: 'voting', trigger: 'vote' });
      } else {
        window.location.href = signInUrl;
      }
      return;
    }
    setSaving(true);
    setErrors({});
    const wasSubmitted = Boolean(submittedAt);
    try {
      const body = { selections: toPayload(selections) };
      if (profileBlock) body.show_on_profile = showOnProfile;
      const { response, data } = await sendWithFreshToken(voting.ballotUrl, {
        method: 'PUT',
        body,
      });
      if (!response.ok) {
        setErrors(data.errors || { base: ['generic'] });
        const firstBad = categories.findIndex((c) => data.errors?.[c.id]);
        if (firstBad >= 0) goTo(firstBad);
        return;
      }
      const saved = fromBallot(data.ballot);
      setSavedSelections(saved);
      setSelections(saved);
      setSubmittedAt(data.ballot.submittedAt);
      if (typeof data.ballot.showOnProfile === 'boolean') {
        setShowOnProfile(data.ballot.showOnProfile);
      }
      setShareUrl(data.shareUrl);
      clearDraft(voting.slug);
      clearReturnAfterSignup();
      setUpdatedVote(wasSubmitted);
      setView('thanks');
      scrollToApp();
    } catch (_) {
      setErrors({ base: ['generic'] });
    } finally {
      setSaving(false);
    }
  };

  // For a ballot already sent the choice is saved straight away (it can be
  // changed after the voting has closed too); otherwise it goes with the vote.
  const changeShowOnProfile = async (next) => {
    setVisibilityError(false);
    setShowOnProfile(next);
    if (!submittedAt) return;

    setVisibilitySaving(true);
    try {
      const { response, data } = await sendWithFreshToken(
        voting.ballotVisibilityUrl,
        { method: 'PATCH', body: { show_on_profile: next } },
      );
      if (!response.ok) throw new Error('visibility not saved');
      setShowOnProfile(Boolean(data.showOnProfile));
    } catch (_) {
      setShowOnProfile(!next);
      setVisibilityError(true);
    } finally {
      setVisibilitySaving(false);
    }
  };

  const profileVisibility = (id) => (
    <ProfileVisibility
      id={id}
      voting={voting}
      checked={showOnProfile}
      // Also while the ballot is being sent: its response sets the box, so a
      // change made meanwhile would be lost.
      saving={visibilitySaving || saving}
      error={visibilityError}
      msg={msg}
      onChange={changeShowOnProfile}
    />
  );

  if (view === 'results' && results) {
    return (
      <div ref={rootRef}>
        {profileBlock && submittedAt && profileVisibility('results')}
        <ResultsView
          categories={categories}
          results={results}
          savedSelections={savedSelections}
          msg={msg}
          strings={strings}
          takeLandingHash={takeLandingHash}
          onBack={() => setView('vote')}
        />
      </div>
    );
  }

  if (view === 'thanks') {
    return (
      <div ref={rootRef}>
        <ThanksView
          voting={voting}
          shareUrl={shareUrl}
          updated={updatedVote}
          msg={msg}
          profileVisibility={
            profileBlock && submittedAt && profileVisibility('thanks')
          }
          onEdit={() => {
            setView('vote');
            goTo(summaryStep);
          }}
        />
      </div>
    );
  }

  const category = categories[step];

  return (
    <div className="voting-app" ref={rootRef}>
      <StatusBar
        voting={voting}
        account={account}
        loading={loading}
        msg={msg}
        hasResults={Boolean(results)}
        onShowResults={() => setView('results')}
      />
      {readOnly && profileBlock && submittedAt && profileVisibility('closed')}

      <div
        className="voting-progress"
        role="group"
        aria-label={msg('progress', {
          done: answeredCount,
          total: categories.length,
        })}
      >
        <div className="voting-progress__bar">
          <span
            style={{
              width: `${(answeredCount / Math.max(categories.length, 1)) * 100}%`,
            }}
          />
        </div>
        <span className="voting-progress__label">
          {msg('progress', { done: answeredCount, total: categories.length })}
        </span>
      </div>

      {step < summaryStep && category ? (
        <CategoryStep
          key={category.id}
          category={category}
          index={step}
          total={categories.length}
          selection={selections[category.id] || emptySelection()}
          errors={errors[category.id]}
          readOnly={readOnly}
          flash={flash}
          strings={strings}
          msg={msg}
          onToggle={(id) => onToggle(category, id)}
          onOther={(text) =>
            updateSelection(
              category,
              setOther(category, selections[category.id], text),
            )
          }
          onBack={() => goTo(step - 1)}
          onNext={() => goTo(step + 1)}
        />
      ) : (
        <SummaryStep
          categories={categories}
          selections={selections}
          errors={errors}
          missingRequired={missingRequired}
          account={account}
          loading={loading}
          readOnly={readOnly}
          saving={saving}
          dirty={dirty}
          submitted={Boolean(submittedAt)}
          shareUrl={shareUrl}
          profileVisibility={
            profileBlock &&
            !readOnly &&
            account.signedIn &&
            (loading || account.eligible || Boolean(submittedAt)) &&
            profileVisibility('summary')
          }
          msg={msg}
          onJump={goTo}
          onSubmit={submit}
          onBack={() => goTo(summaryStep - 1)}
        />
      )}

      <nav className="voting-steps" aria-label={msg('all_nominations')}>
        <h2 className="voting-steps__title">{msg('all_nominations')}</h2>
        <ol className="voting-steps__list">
          {categories.map((c, index) => {
            const answered = isAnswered(selections[c.id]);
            return (
              <li key={c.id}>
                <button
                  type="button"
                  className={`voting-steps__item${index === step ? ' voting-steps__item--current' : ''}${
                    answered ? ' voting-steps__item--answered' : ''
                  }${errors[c.id] ? ' voting-steps__item--error' : ''}`}
                  aria-current={index === step ? 'step' : undefined}
                  onClick={() => goTo(index)}
                >
                  <span className="voting-steps__number" aria-hidden="true">
                    {answered ? '✓' : index + 1}
                  </span>
                  <span className="voting-steps__name">
                    {c.title}
                    {c.required && (
                      <span
                        className="voting-steps__required"
                        title={msg('required')}
                      >
                        {' '}
                        *
                      </span>
                    )}
                  </span>
                </button>
              </li>
            );
          })}
          <li>
            <button
              type="button"
              className={`voting-steps__item voting-steps__item--summary${step === summaryStep ? ' voting-steps__item--current' : ''}`}
              aria-current={step === summaryStep ? 'step' : undefined}
              onClick={() => goTo(summaryStep)}
            >
              <span className="voting-steps__number" aria-hidden="true">
                ★
              </span>
              <span className="voting-steps__name">{msg('summary_title')}</span>
            </button>
          </li>
        </ol>
      </nav>
    </div>
  );
}

function StatusBar({
  voting,
  account,
  loading,
  msg,
  hasResults,
  onShowResults,
}) {
  let text = '';
  if (voting.status === 'upcoming')
    text = msg('status_upcoming', { date: voting.opensAtText });
  else if (voting.status === 'closed') text = msg('status_closed');
  else if (voting.status === 'draft') text = msg('status_draft');
  else if (voting.closesAtText)
    text = msg('status_open_until', { date: voting.closesAtText });

  const reason =
    !loading && account.signedIn && !account.eligible && account.reason;
  const guestHint = !account.signedIn && voting.status === 'open';
  // Results are shown once an admin publishes them, even while voting is
  // still open (or has no closing date).
  const showResultsButton = hasResults;
  if (
    !text &&
    !reason &&
    !guestHint &&
    !hasResults &&
    voting.status !== 'closed'
  ) {
    return null;
  }
  return (
    <div className="voting-status">
      {text && <p className="voting-status__text">{text}</p>}
      {voting.status === 'closed' && !hasResults && (
        <p className="voting-status__text">{msg('results_soon')}</p>
      )}
      {showResultsButton && (
        <button
          type="button"
          className="crayons-btn crayons-btn--secondary"
          onClick={onShowResults}
        >
          {msg('show_results')}
        </button>
      )}
      {reason && reason !== 'closed' && reason !== 'upcoming' && (
        <p className="crayons-notice crayons-notice--warning" role="status">
          {msg(`reason_${reason}`)}
        </p>
      )}
      {guestHint && <p className="voting-status__hint">{msg('guest_hint')}</p>}
    </div>
  );
}

function hintFor(category, msg) {
  if (category.ranked) {
    return msg('hint_ranked', {
      count: category.maxChoices,
      points: category.points.join(' · '),
    });
  }
  if (isSingleChoice(category)) return msg('hint_single');
  return msg('hint_multi', { count: category.maxChoices });
}

function CategoryStep({
  category,
  index,
  total,
  selection,
  errors,
  readOnly,
  flash,
  strings,
  msg,
  onToggle,
  onOther,
  onBack,
  onNext,
}) {
  const count = pickCount(selection);
  const multi = !isSingleChoice(category);
  const full = multi && count >= category.maxChoices;
  const answered = count > 0;

  return (
    <section
      className="voting-step"
      aria-labelledby={`voting-step-${category.id}`}
    >
      <header className="voting-step__header">
        <p className="voting-step__counter">
          {msg('step', { current: index + 1, total })}
          <span
            className={`voting-step__tag${category.required ? ' voting-step__tag--required' : ''}`}
          >
            {category.required ? msg('required') : msg('optional')}
          </span>
        </p>
        <h2 className="voting-step__title" id={`voting-step-${category.id}`}>
          {category.title}
        </h2>
        {category.description && (
          <p className="voting-step__description">{category.description}</p>
        )}
        {!readOnly && (
          <p className="voting-step__hint">
            {hintFor(category, msg)}
            {multi && (
              <span className="voting-step__count">
                {' '}
                {msg('selected_count', { count, max: category.maxChoices })}
              </span>
            )}
          </p>
        )}
      </header>

      {errors && (
        <p className="crayons-notice crayons-notice--danger mb-4" role="alert">
          {errors.map((code) => msg(`error_${code}`)).join(' ')}
        </p>
      )}

      <ul className={`voting-grid voting-grid--${category.cardStyle}`}>
        {category.nominees.map((nominee) => {
          const position = selection.ids.indexOf(nominee.id);
          const selected = position >= 0;
          return (
            <NomineeCard
              key={nominee.id}
              nominee={nominee}
              cardStyle={category.cardStyle}
              selected={selected}
              place={category.ranked && selected ? position + 1 : undefined}
              unavailable={!selected && full}
              readOnly={readOnly}
              strings={strings}
              onToggle={onToggle}
            />
          );
        })}
      </ul>

      {category.allowOther && !readOnly && (
        <div className="voting-other crayons-field">
          <label
            className="crayons-field__label"
            htmlFor={`voting-other-${category.id}`}
          >
            {msg('other_label')}
          </label>
          <input
            id={`voting-other-${category.id}`}
            type="text"
            className="crayons-textfield"
            maxLength={100}
            placeholder={msg('other_placeholder')}
            value={selection.other}
            disabled={full && !selection.other.trim()}
            onInput={(event) => onOther(event.currentTarget.value)}
          />
        </div>
      )}

      {/* Sticks to the bottom of the screen while this step is in view. The
          status line stays mounted so screen readers announce new text. */}
      <footer className="voting-step__nav">
        <p className="voting-step__flash" role="status">
          {flash}
        </p>
        {index > 0 ? (
          <button
            type="button"
            className="crayons-btn crayons-btn--secondary"
            onClick={onBack}
          >
            ← {msg('back')}
          </button>
        ) : (
          <span />
        )}
        {multi && !readOnly && (
          <span className="voting-step__nav-count" aria-live="polite">
            {msg('selected_count', { count, max: category.maxChoices })}
          </span>
        )}
        <button
          type="button"
          className={`crayons-btn${answered || readOnly || index === total - 1 ? '' : ' crayons-btn--secondary'}`}
          onClick={onNext}
        >
          {index === total - 1
            ? msg('to_summary')
            : answered || readOnly
              ? msg('next')
              : msg('skip')}{' '}
          →
        </button>
      </footer>
    </section>
  );
}

function SummaryStep({
  categories,
  selections,
  errors,
  missingRequired,
  account,
  loading,
  readOnly,
  saving,
  dirty,
  submitted,
  shareUrl,
  profileVisibility,
  msg,
  onJump,
  onSubmit,
  onBack,
}) {
  // While the ballot request is in flight we don't know eligibility yet: keep
  // the button in place (disabled) instead of letting it pop in later.
  const canSubmit =
    !readOnly && (!account.signedIn || account.eligible || loading);
  const answered = categories.filter((c) =>
    isAnswered(selections[c.id]),
  ).length;
  let buttonLabel = submitted ? msg('update') : msg('submit');
  if (!account.signedIn) buttonLabel = msg('sign_in_to_vote');
  if (saving) buttonLabel = msg('saving');

  return (
    <section
      className="voting-step voting-summary"
      aria-labelledby="voting-summary-title"
    >
      <header className="voting-step__header">
        <h2 className="voting-step__title" id="voting-summary-title">
          {msg('summary_title')}
        </h2>
        {!readOnly && (
          <p className="voting-step__description">{msg('summary_hint')}</p>
        )}
      </header>

      <ol className="voting-summary__list">
        {categories.map((category, index) => {
          const selection = selections[category.id] || emptySelection();
          const nominees = selection.ids
            .map((id) => category.nominees.find((n) => n.id === id))
            .filter(Boolean);
          return (
            <li
              key={category.id}
              className={`voting-summary__item${errors[category.id] ? ' voting-summary__item--error' : ''}`}
            >
              <button
                type="button"
                className="voting-summary__button"
                onClick={() => onJump(index)}
              >
                <span className="voting-summary__name">
                  {category.title}
                  {category.required && ' *'}
                </span>
                <span className="voting-summary__picks">
                  {nominees.length === 0 && !selection.other.trim() && (
                    <span className="voting-summary__empty">
                      {msg('nothing_selected')}
                    </span>
                  )}
                  {nominees.map((nominee, place) => (
                    <span key={nominee.id} className="voting-summary__pick">
                      {nominee.imageUrl && (
                        <img src={nominee.imageUrl} alt="" loading="lazy" />
                      )}
                      <span>
                        {category.ranked ? `${place + 1}. ` : ''}
                        {nominee.title}
                      </span>
                    </span>
                  ))}
                  {selection.other.trim() && (
                    <span className="voting-summary__pick">
                      <span>
                        {msg('other_label')}: {selection.other.trim()}
                      </span>
                    </span>
                  )}
                </span>
              </button>
            </li>
          );
        })}
      </ol>

      {errors.base && (
        <p className="crayons-notice crayons-notice--danger" role="alert">
          {errors.base.map((code) => msg(`error_${code}`, {})).join(' ')}
        </p>
      )}
      {missingRequired.length > 0 && !readOnly && (
        <p className="crayons-notice crayons-notice--warning" role="status">
          {msg('missing_required', {
            list: missingRequired.map((c) => c.title).join(', '),
          })}
        </p>
      )}
      {profileVisibility}

      <footer className="voting-step__nav">
        <button
          type="button"
          className="crayons-btn crayons-btn--secondary"
          onClick={onBack}
        >
          ← {msg('back')}
        </button>
        {canSubmit && (
          <button
            type="button"
            className="crayons-btn crayons-btn--l"
            onClick={onSubmit}
            disabled={
              saving ||
              loading ||
              answered === 0 ||
              missingRequired.length > 0 ||
              (submitted && !dirty)
            }
          >
            {buttonLabel}
          </button>
        )}
      </footer>
      {!account.signedIn && canSubmit && (
        <p className="voting-status__hint mt-2">{msg('sign_in_hint')}</p>
      )}
      {submitted && !dirty && !readOnly && (
        <p className="voting-status__hint mt-2">
          {msg('already_voted')}{' '}
          {shareUrl && <a href={shareUrl}>{msg('see_my_picks')}</a>}
        </p>
      )}
    </section>
  );
}

function ThanksView({
  voting,
  shareUrl,
  updated,
  msg,
  profileVisibility,
  onEdit,
}) {
  const [copied, setCopied] = useState(false);
  const [imageReady, setImageReady] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const imageUrl = shareUrl ? `${shareUrl}/image?attempt=${attempt}` : null;

  const copy = async () => {
    try {
      await navigator.clipboard.writeText(shareUrl);
      setCopied(true);
      setTimeout(() => setCopied(false), 2500);
    } catch (_) {
      window.prompt(msg('share_copy'), shareUrl); // eslint-disable-line no-alert
    }
  };

  const nativeShare = () => {
    navigator.share?.({ title: voting.title, url: shareUrl }).catch(() => {});
  };

  const encoded = encodeURIComponent(shareUrl || '');
  const text = encodeURIComponent(msg('share_text', { title: voting.title }));

  return (
    <section className="voting-thanks crayons-card">
      <h2 className="voting-thanks__title">
        {updated ? msg('thanks_updated') : msg('thanks_title')}
      </h2>
      {voting.closesAtText && (
        <p className="voting-thanks__text">
          {msg('thanks_body', { date: voting.closesAtText })}
        </p>
      )}

      {shareUrl && (
        <div className="voting-share">
          <h3 className="voting-share__title">{msg('share_title')}</h3>
          <div
            className={`voting-share__preview${
              imageReady ? '' : ' voting-share__preview--loading'
            }`}
          >
            {!imageReady && (
              <span className="voting-share__loading">
                {msg('image_generating')}
              </span>
            )}
            {imageUrl && (
              <img
                src={imageUrl}
                alt={msg('share_image_alt', { title: voting.title })}
                onLoad={() => setImageReady(true)}
                onError={() =>
                  attempt < 8 && setTimeout(() => setAttempt(attempt + 1), 3000)
                }
                style={{ visibility: imageReady ? 'visible' : 'hidden' }}
              />
            )}
          </div>
          <div className="voting-share__actions">
            <a
              className="crayons-btn"
              href={`${shareUrl}/image`}
              download={`${voting.slug}.png`}
            >
              {msg('share_download')}
            </a>
            <button
              type="button"
              className="crayons-btn crayons-btn--secondary"
              onClick={copy}
            >
              {copied ? msg('share_copied') : msg('share_copy')}
            </button>
            {typeof navigator !== 'undefined' && navigator.share && (
              <button
                type="button"
                className="crayons-btn crayons-btn--secondary"
                onClick={nativeShare}
              >
                {msg('share_native')}
              </button>
            )}
          </div>
          <div className="voting-share__networks">
            <span className="voting-share__networks-label">
              {msg('share_on')}
            </span>
            {[
              [
                'Telegram',
                `https://t.me/share/url?url=${encoded}&text=${text}`,
              ],
              ['X', `https://x.com/intent/post?url=${encoded}&text=${text}`],
              [
                'Bluesky',
                `https://bsky.app/intent/compose?text=${text}%20${encoded}`,
              ],
              [
                'Facebook',
                `https://www.facebook.com/sharer/sharer.php?u=${encoded}`,
              ],
            ].map(([name, href]) => (
              <a
                key={name}
                className="crayons-btn crayons-btn--outlined crayons-btn--s"
                href={href}
                target="_blank"
                rel="noopener noreferrer"
              >
                {name}
              </a>
            ))}
          </div>
          <a className="voting-share__page" href={shareUrl}>
            {msg('see_my_picks')}
          </a>
        </div>
      )}
      {profileVisibility}

      <button
        type="button"
        className="crayons-btn crayons-btn--ghost mt-4"
        onClick={onEdit}
      >
        {msg('edit_answers')}
      </button>
    </section>
  );
}

// The member's choice to show their picks on their profile, until the date
// the voting's admin set.
function ProfileVisibility({
  id,
  voting,
  checked,
  saving,
  error,
  msg,
  onChange,
}) {
  const inputId = `voting-show-on-profile-${id}`;
  return (
    <div className="voting-profile-visibility">
      <div className="crayons-field crayons-field--checkbox">
        <input
          type="checkbox"
          id={inputId}
          className="crayons-checkbox"
          checked={checked}
          disabled={saving}
          onChange={(event) => onChange(event.currentTarget.checked)}
        />
        <label htmlFor={inputId} className="crayons-field__label">
          {msg('show_on_profile', { date: voting.profileBlockUntilText })}
        </label>
      </div>
      {error && (
        <p className="crayons-notice crayons-notice--danger mt-2" role="alert">
          {msg('show_on_profile_error')}
        </p>
      )}
    </div>
  );
}

const RESULTS_NAV_ID = 'voting-results-nav';
const resultsSectionId = (category) => `voting-results-${category.id}`;

function ResultsView({
  categories,
  results,
  savedSelections,
  msg,
  strings,
  takeLandingHash,
  onBack,
}) {
  // The page is client-rendered, so the browser's own jump to a shared link's
  // nomination (#voting-results-12) found nothing to jump to: do it now.
  useEffect(() => {
    const hash = takeLandingHash();
    if (!hash || !hash.startsWith('#voting-results-')) return;
    let target = null;
    try {
      target = document.getElementById(decodeURIComponent(hash.slice(1)));
    } catch (_) {
      // A malformed hash: stay at the top.
    }
    target?.scrollIntoView({ block: 'start' });
    // Only on mount: later hash changes are the browser's own anchor jumps.
  }, []);

  return (
    <div className="voting-results">
      <h2 className="voting-results__title">{msg('results_title')}</h2>
      <p className="voting-status__text">
        {msg('ballots_count', { count: results.ballotsCount })}
      </p>
      <nav
        id={RESULTS_NAV_ID}
        className="voting-results__nav"
        aria-label={msg('results_nav')}
      >
        <ol className="voting-results__nav-list">
          {categories.map((category, index) => (
            <li key={category.id}>
              <a
                className="voting-results__nav-link"
                href={`#${resultsSectionId(category)}`}
              >
                <span className="voting-results__nav-number" aria-hidden="true">
                  {index + 1}
                </span>
                <span className="voting-results__nav-name">
                  {category.title}
                </span>
              </a>
            </li>
          ))}
        </ol>
      </nav>
      {categories.map((category) => {
        const categoryResult = results.categories[category.id] || {
          rows: [],
          voters: 0,
        };
        const mine = savedSelections[category.id]?.ids || [];
        const byId = Object.fromEntries(
          category.nominees.map((n) => [n.id, n]),
        );
        return (
          <section
            key={category.id}
            id={resultsSectionId(category)}
            className="voting-results__category"
          >
            <h3 className="voting-step__title">{category.title}</h3>
            <p className="voting-step__counter">
              {msg('voters_count', { count: categoryResult.voters })}
            </p>
            <ol className="voting-results__rows">
              {categoryResult.rows.map((row) => {
                const nominee = byId[row.nomineeId];
                if (!nominee) return null;
                // place comes from the server: tied rows share it, and a
                // nominee nobody voted for has none.
                const winner = row.place === 1;
                return (
                  <li
                    key={row.nomineeId}
                    className={`voting-results__row${winner ? ' voting-results__row--winner' : ''}`}
                  >
                    <span className="voting-results__place">
                      {winner ? '🏆' : (row.place ?? '—')}
                    </span>
                    {nominee.imageUrl && (
                      <img
                        className="voting-results__image"
                        src={nominee.imageUrl}
                        alt=""
                        loading="lazy"
                      />
                    )}
                    <span className="voting-results__body">
                      <span className="voting-results__name">
                        {nominee.title}
                        {mine.includes(nominee.id) && (
                          <span className="voting-results__mine">
                            {msg('your_pick')}
                          </span>
                        )}
                      </span>
                      <span className="voting-results__bar">
                        <span style={{ width: `${row.share}%` }} />
                      </span>
                    </span>
                    <span className="voting-results__points">
                      {category.ranked
                        ? msg('points', { count: row.points })
                        : msg('votes', { count: row.votes })}
                      {category.ranked && (
                        <span className="voting-results__firsts">
                          {msg('first_places', { count: row.firsts ?? 0 })}
                        </span>
                      )}
                    </span>
                  </li>
                );
              })}
            </ol>
            {category.ranked && (
              <p className="voting-step__hint">{msg('ranked_tie_hint')}</p>
            )}
            <a className="voting-results__to-nav" href={`#${RESULTS_NAV_ID}`}>
              <span aria-hidden="true">↑ </span>
              {msg('back_to_nav')}
            </a>
          </section>
        );
      })}
      {strings.results_footer && (
        <p className="voting-status__hint">{msg('results_footer')}</p>
      )}
      <div className="voting-results__actions">
        <button
          type="button"
          className="crayons-btn crayons-btn--secondary"
          onClick={onBack}
        >
          {msg('back_to_voting')}
        </button>
      </div>
    </div>
  );
}

VotingApp.propTypes = {
  voting: PropTypes.object.isRequired,
  categories: PropTypes.array.isRequired,
  results: PropTypes.object,
  strings: PropTypes.object.isRequired,
  signInUrl: PropTypes.string.isRequired,
};

import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { send } from './api';
import { showFacts } from './showFacts';

const STALE_AFTER = 15000;
const LONGEST_TIMER = 2 ** 31 - 1;
// While a raffle waits for its draw, which normally takes up to five minutes. After
// some ten minutes something is wrong, and the page asks only now and then.
const DRAW_CHECK = 30000;
const QUICK_CHECKS = 20;
const SLOW_DRAW_CHECK = 5 * 60000;

/**
 * What the server knows about this member (Giveaways::MemberState). Every
 * answer replaces it as a whole, so the page never shows its own guess.
 *
 * @param {string} url address of the giveaway
 * @param {(string|null)[]} dates moments after which the state changes by itself
 */
export function useMemberState(url, dates) {
  const [state, setState] = useState(null);
  const [loadError, setLoadError] = useState(null);
  const [busy, setBusy] = useState(null);
  // An answer to a reload that was asked before an action, or while it was
  // running, is out of date: the count changes at both ends of an action.
  const actionRef = useRef({ running: false, count: 0 });
  const aliveRef = useRef(true);
  const loadedAtRef = useRef(0);

  const accept = useCallback((data) => {
    const receivedAt = Date.now();
    loadedAtRef.current = receivedAt;
    setLoadError(null);
    // "So many seconds left" is counted from here.
    setState({ ...data, receivedAt });
    showFacts(data.facts);
  }, []);

  const reload = useCallback(async () => {
    const { count } = actionRef.current;
    const { data, error } = await send(`${url}/state`);
    if (!aliveRef.current || actionRef.current.count !== count) return null;
    if (data?.phase) {
      accept(data);
      return data;
    }
    setLoadError(error || 'generic');
    return null;
  }, [url, accept]);

  /** @returns {Promise<{state: object|null, error: string|null}|null>} null: not sent */
  const act = useCallback(
    async (name, body, method = 'POST') => {
      const action = actionRef.current;
      if (action.running) return null;
      action.running = true;
      action.count += 1;
      setBusy(name);
      const { data, error } = await send(`${url}/${name}`, {
        method,
        body,
      });
      action.count += 1;
      let newState = data?.phase ? data : null;
      if (aliveRef.current) {
        if (newState) accept(newState);
        // The answer got lost, and the server may have done its part.
        else newState = await reload();
      }
      action.running = false;
      if (!aliveRef.current) return null;
      setBusy(null);
      return { state: newState, error };
    },
    [url, accept, reload],
  );

  useEffect(() => {
    aliveRef.current = true;
    reload();
    // Back to this tab, from the browser's page cache or online again: the
    // member may have signed out or opened the giveaway somewhere else.
    const refresh = () => {
      if (
        document.visibilityState === 'visible' &&
        !actionRef.current.running &&
        Date.now() - loadedAtRef.current > STALE_AFTER
      ) {
        reload();
      }
    };
    document.addEventListener('visibilitychange', refresh);
    window.addEventListener('pageshow', refresh);
    window.addEventListener('online', refresh);
    return () => {
      aliveRef.current = false;
      document.removeEventListener('visibilitychange', refresh);
      window.removeEventListener('pageshow', refresh);
      window.removeEventListener('online', refresh);
    };
  }, [reload]);

  // The giveaway opens or closes while the page is on the screen. Not everybody
  // in the same second.
  const next = Math.min(
    ...[
      ...dates,
      state?.pool?.extraOpensAt,
      // They may have been moved since the page was opened.
      state?.raffle?.opensAt,
      state?.raffle?.closesAt,
    ]
      .map((iso) => Date.parse(iso) - Date.now())
      .filter((wait) => wait > 0),
  );
  useEffect(() => {
    if (!state || next > LONGEST_TIMER) return undefined;
    const timer = setTimeout(reload, next + 1000 + Math.random() * 4000);
    return () => clearTimeout(timer);
    // Counted anew with every state.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [state, reload]);

  // Also when this computer's clock is fast and the server still says "open".
  const awaitingDraw =
    state?.phase === 'drawing' ||
    (state?.phase === 'open' &&
      Date.parse(state.raffle?.closesAt) <= Date.now());
  useEffect(() => {
    if (!awaitingDraw) return undefined;
    let timer;
    let checks = 0;
    let stopped = false;
    const wait = () => {
      const pause = checks < QUICK_CHECKS ? DRAW_CHECK : SLOW_DRAW_CHECK;
      timer = setTimeout(
        async () => {
          checks += 1;
          // A tab in the background asks when somebody comes back to it.
          if (
            document.visibilityState === 'visible' &&
            !actionRef.current.running
          ) {
            await reload();
          }
          if (!stopped) wait();
        },
        pause * (1 + Math.random() / 2),
      );
    };
    wait();
    return () => {
      stopped = true;
      clearTimeout(timer);
    };
  }, [awaitingDraw, reload]);

  return { state, loadError, busy, act, reload };
}

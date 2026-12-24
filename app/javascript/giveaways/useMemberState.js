import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { send } from './api';

const STALE_AFTER = 15000;
const LONGEST_TIMER = 2 ** 31 - 1;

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
    loadedAtRef.current = Date.now();
    setLoadError(null);
    setState(data);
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
    async (name, body) => {
      const action = actionRef.current;
      if (action.running) return null;
      action.running = true;
      action.count += 1;
      setBusy(name);
      const { data, error } = await send(`${url}/${name}`, {
        method: 'POST',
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
    ...[...dates, state?.pool?.extraOpensAt]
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

  return { state, loadError, busy, act, reload };
}

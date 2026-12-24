import { useEffect, useRef } from 'preact/hooks';

const CHECK = 15000;
const JITTER = 5000;
const SPREAD = 3000;
const SHORTEST_PAUSE = 5000;

/**
 * Waits for games that other members are choosing from. Somebody may give them back
 * at any moment, so the page looks at the state now and then (it only reads), and
 * asks for cards itself when the time of the first game is over. Nothing happens while
 * `watching` is false: in a background tab it would keep games for nobody.
 *
 * @param {boolean} watching
 * @param {number|null} freeAt when to ask for cards, in milliseconds
 * @param {boolean} due is it time?
 * @param {Function} reload reads the state
 * @param {Function} ask asks for cards
 */
export function useFreeGames({ watching, freeAt, due, reload, ask }) {
  useEffect(() => {
    if (!watching) return undefined;
    let timer;
    const wait = () => {
      timer = setTimeout(
        () => {
          reload();
          wait();
        },
        CHECK + Math.random() * JITTER,
      );
    };
    wait();
    return () => clearTimeout(timer);
  }, [watching, reload]);

  const askRef = useRef(ask);
  askRef.current = ask;
  const lastRef = useRef({ at: 0, freeAt: null });
  const ready = watching && due;
  useEffect(() => {
    // Once for every countdown: when the answer didn't come, the next look at the
    // state brings a new one.
    if (!ready || !freeAt || lastRef.current.freeAt === freeAt) {
      return undefined;
    }
    const pause = Math.max(lastRef.current.at + SHORTEST_PAUSE - Date.now(), 0);
    const timer = setTimeout(
      () => {
        lastRef.current = { at: Date.now(), freeAt };
        askRef.current();
      },
      // Not everybody in the same second.
      pause + Math.random() * SPREAD,
    );
    return () => clearTimeout(timer);
  }, [ready, freeAt]);
}

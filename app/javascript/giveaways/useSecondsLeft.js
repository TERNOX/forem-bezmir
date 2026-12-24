import { useEffect, useState } from 'preact/hooks';

/**
 * Counts down to a moment. The rest is worked out from the clock every time: a tab in
 * the background or a computer that slept doesn't lose any seconds.
 *
 * @param {number|null} until in milliseconds, like Date.now()
 * @returns {number|null} whole seconds, 0 when the time is over; null without a moment
 */
export function useSecondsLeft(until) {
  const [, setTick] = useState(0);
  useEffect(() => {
    if (!until) return undefined;
    let timer;
    const update = () => {
      clearTimeout(timer);
      setTick((tick) => tick + 1);
      const rest = until - Date.now();
      // Until the next whole second.
      if (rest > 0) timer = setTimeout(update, rest % 1000 || 1000);
    };
    update();
    document.addEventListener('visibilitychange', update);
    return () => {
      clearTimeout(timer);
      document.removeEventListener('visibilitychange', update);
    };
  }, [until]);

  return until ? Math.max(Math.ceil((until - Date.now()) / 1000), 0) : null;
}

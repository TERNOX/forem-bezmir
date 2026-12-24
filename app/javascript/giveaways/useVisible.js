import { useEffect, useState } from 'preact/hooks';

const visible = () => document.visibilityState === 'visible';

/** Is this tab on the screen? */
export function useVisible() {
  const [value, setValue] = useState(visible);
  useEffect(() => {
    const update = () => setValue(visible());
    update();
    document.addEventListener('visibilitychange', update);
    return () => document.removeEventListener('visibilitychange', update);
  }, []);
  return value;
}

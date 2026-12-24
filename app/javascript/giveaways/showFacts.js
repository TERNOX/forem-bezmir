/**
 * The line under the title of the page: dates, how many games are left. It is part
 * of the page's HTML, and here it follows what the server says later: a game is
 * taken, the draw is moved.
 *
 * @param {string[]} [facts]
 */
export function showFacts(facts) {
  const list = document.getElementById('giveaway-facts');
  if (!list || !facts) return;

  const shown = [...list.children].map((item) => item.textContent);
  if (shown.join('\n') === facts.join('\n')) return;

  list.replaceChildren(
    ...facts.map((fact) => {
      const item = document.createElement('li');
      item.textContent = fact;
      return item;
    }),
  );
}

/**
 * Puts what is less than `distance` pixels from the first of a group into that group, so that
 * markers do not cover each other.
 */
export function grouped<T>(
  items: T[],
  at: (item: T) => { x: number; y: number },
  distance: number,
): T[][] {
  const groups: { x: number; y: number; items: T[] }[] = [];
  for (const item of items) {
    const { x, y } = at(item);
    const near = groups.find((group) => Math.hypot(group.x - x, group.y - y) < distance);
    if (near) near.items.push(item);
    else groups.push({ x, y, items: [item] });
  }
  return groups.map((group) => group.items);
}

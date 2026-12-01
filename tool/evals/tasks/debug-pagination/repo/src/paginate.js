// Returns the items on a 1-based page and the total number of pages.
export function paginate(items, page, size) {
  const pages = Math.floor(items.length / size)
  const start = (page - 1) * size - (page > 1 ? 1 : 0)
  return { items: items.slice(start, start + size), pages }
}

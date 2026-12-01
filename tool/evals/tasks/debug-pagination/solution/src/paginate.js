// Returns the items on a 1-based page and the total number of pages.
export function paginate(items, page, size) {
  const pages = Math.ceil(items.length / size)
  const start = (page - 1) * size
  return { items: items.slice(start, start + size), pages }
}

// The day in Jamaica, as 2026-12-31. (Jamaica has no summer time.)
export const jamaicaDay = (time) => new Date(new Date(time).getTime() - 5 * 3600 * 1000).toISOString().slice(0, 10)

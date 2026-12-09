// A day as Actual writes it, YYYY-MM-DD, in the job's time zone (TZ, from
// .env), for a time Up gives with its own offset.

const pad = (n) => String(n).padStart(2, '0');

/**
 * @param {number|string|Date} time
 * @returns {string} YYYY-MM-DD
 */
export function localDay(time) {
  const d = new Date(time);
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

// Up's API (https://github.com/up-banking/api), read with a partner's personal
// access token: GET requests alone, for their accounts and transactions.
//
// The token is in every request, so a request goes to the API's own origin
// and nowhere else: a page's next link on another host is refused, never
// followed, and so is a redirect. Every field the feed uses is checked
// against the published API before it is trusted, and a field that has
// changed fails the run naming its path, never its value. Up calls the API
// beta.

import { setTimeout as sleep } from 'node:timers/promises';

const TIMEOUT = 30_000;
const TRIES = 3;
const PAGE_SIZE = 100;
const MAX_PAGES = 200;

/** A request Up refused or never answered; transient when a later run may succeed. */
export class UpError extends Error {
  /**
   * @param {string} message
   * @param {{status?: number|null, transient?: boolean}} [options]
   */
  constructor(message, { status = null, transient = false } = {}) {
    super(message);
    this.status = status;
    this.transient = transient;
  }
}

/**
 * A client for one token.
 * @param {string} apiURL the API's base, such as https://api.up.com.au/api/v1
 * @param {string} token
 */
export function client(apiURL, token) {
  const origin = new URL(apiURL).origin;

  async function get(url) {
    const target = new URL(url);
    if (target.origin !== origin) throw new UpError(`Up's answer pointed at another host, ${target.host}; nothing was sent there`);
    let last;
    for (let attempt = 1; attempt <= TRIES; attempt += 1) {
      const abort = new AbortController();
      const timer = setTimeout(() => abort.abort(), TIMEOUT);
      let response = null;
      let text;
      try {
        response = await fetch(target, {
          headers: { authorization: `Bearer ${token}`, accept: 'application/json' },
          redirect: 'error',
          signal: abort.signal,
        });
        if (response.ok) text = await response.text();
      } catch (e) {
        last = new UpError(`Up did not answer (${e.cause?.code || e.name})`, { transient: true });
      } finally {
        clearTimeout(timer);
      }
      if (!response || (response.ok && text === undefined)) {
        if (attempt < TRIES) await sleep(attempt * 1000);
        continue;
      }
      if (response.ok) {
        try {
          return JSON.parse(text);
        } catch {
          throw new UpError(`Up's answer to ${target.pathname} was not JSON`);
        }
      }
      await response.body?.cancel().catch(() => {});
      if (response.status === 401) throw new UpError('Up refused the token', { status: 401 });
      if (response.status !== 429 && response.status < 500) throw new UpError(`Up answered ${response.status}`, { status: response.status });
      last = new UpError(`Up answered ${response.status}`, { status: response.status, transient: true });
      const wait = Number(response.headers.get('retry-after'));
      if (attempt < TRIES) await sleep(Number.isFinite(wait) && wait > 0 ? Math.min(wait, 30) * 1000 : attempt * 1000);
    }
    throw last;
  }

  /** Every item of a listing, following each page's next link. */
  async function all(path, query) {
    const first = new URL(`${apiURL}${path}`);
    for (const [k, v] of Object.entries({ 'page[size]': PAGE_SIZE, ...query })) first.searchParams.set(k, String(v));
    const items = [];
    let url = first.href;
    for (let page = 0; url; page += 1) {
      if (page === MAX_PAGES) throw new UpError(`Up's listing of ${path} ran past ${MAX_PAGES} pages`);
      const body = await get(url);
      need(body && Array.isArray(body.data), `${path}: data`);
      need(body.links && (body.links.next === null || typeof body.links.next === 'string'), `${path}: links.next`);
      items.push(...body.data);
      url = body.links.next;
    }
    return items;
  }

  return {
    /**
     * The token's accounts, a joint one such as 2Up among them.
     * @returns {Promise<Array<{id: string, name: string, balance: number, joint: boolean}>>}
     */
    async accounts() {
      return (await all('/accounts')).map(readAccount);
    },
    /**
     * An account's transactions in one status, created from `since` on.
     * @param {string} accountId
     * @param {{status: 'SETTLED'|'HELD', since?: string}} filter
     * @returns {Promise<Transaction[]>}
     */
    async transactions(accountId, { status, since }) {
      const query = { 'filter[status]': status };
      if (since) query['filter[since]'] = since;
      return (await all(`/accounts/${encodeURIComponent(accountId)}/transactions`, query))
        .map(readTransaction)
        .filter((t) => t.status === status);
    },
  };
}

function need(condition, path) {
  if (!condition) throw new UpError(`Up's answer differs from its published API at ${path}`);
}

function isMoney(m) {
  return Boolean(m) && typeof m === 'object' && typeof m.currencyCode === 'string' && typeof m.value === 'string'
    && Number.isSafeInteger(m.valueInBaseUnits);
}

const isTime = (s) => typeof s === 'string' && !Number.isNaN(Date.parse(s));

/**
 * One account, checked: its ID, its name in the Up app, its available
 * balance in cents, which counts what is held, and whether it is joint, as
 * 2Up is: ownershipType INDIVIDUAL or JOINT, the two values Up returns.
 * @param {any} a
 */
export function readAccount(a, i) {
  const at = `/accounts: data[${i}]`;
  need(a && typeof a.id === 'string' && a.id, `${at}.id`);
  need(a.attributes && typeof a.attributes.displayName === 'string', `${at}.attributes.displayName`);
  need(isMoney(a.attributes.balance) && a.attributes.balance.currencyCode === 'AUD', `${at}.attributes.balance`);
  need(a.attributes.ownershipType === 'INDIVIDUAL' || a.attributes.ownershipType === 'JOINT', `${at}.attributes.ownershipType`);
  return {
    id: a.id,
    name: a.attributes.displayName,
    balance: a.attributes.balance.valueInBaseUnits,
    joint: a.attributes.ownershipType === 'JOINT',
  };
}

/**
 * One transaction, checked, as the feed keeps it: amounts in cents, the
 * foreign amount as Up prints it, related resources by ID.
 * @param {any} t
 * @returns {Transaction}
 */
export function readTransaction(t, i) {
  const at = `transactions: data[${i}]`;
  need(t && typeof t.id === 'string' && t.id, `${at}.id`);
  const a = t.attributes;
  need(a && typeof a === 'object', `${at}.attributes`);
  need(a.status === 'HELD' || a.status === 'SETTLED', `${at}.attributes.status`);
  need(typeof a.description === 'string', `${at}.attributes.description`);
  need(a.rawText === null || typeof a.rawText === 'string', `${at}.attributes.rawText`);
  need(a.message === null || typeof a.message === 'string', `${at}.attributes.message`);
  need(isMoney(a.amount) && a.amount.currencyCode === 'AUD', `${at}.attributes.amount`);
  need(a.foreignAmount === null || isMoney(a.foreignAmount), `${at}.attributes.foreignAmount`);
  need(a.cashback === null || a.cashback === undefined || (typeof a.cashback.description === 'string'
    && isMoney(a.cashback.amount) && a.cashback.amount.currencyCode === 'AUD'), `${at}.attributes.cashback`);
  need(a.note === null || a.note === undefined || typeof a.note.text === 'string', `${at}.attributes.note`);
  need(isTime(a.createdAt), `${at}.attributes.createdAt`);
  // Who made it: on a joint account, whose card was used.
  need(a.performingCustomer === null || a.performingCustomer === undefined
    || (typeof a.performingCustomer === 'object' && typeof a.performingCustomer.displayName === 'string'),
  `${at}.attributes.performingCustomer`);
  need(a.settledAt === null || isTime(a.settledAt), `${at}.attributes.settledAt`);
  const r = t.relationships;
  need(r && typeof r === 'object', `${at}.relationships`);
  const ref = (name, type) => {
    const d = r[name]?.data;
    need(r[name] && (d === null || (d && d.type === type && typeof d.id === 'string')), `${at}.relationships.${name}`);
    return d ? d.id : null;
  };
  return {
    id: t.id,
    status: a.status,
    createdAt: a.createdAt,
    settledAt: a.settledAt,
    amount: a.amount.valueInBaseUnits,
    description: a.description,
    rawText: a.rawText,
    message: a.message,
    foreign: a.foreignAmount ? { currencyCode: a.foreignAmount.currencyCode, value: a.foreignAmount.value } : null,
    cashback: a.cashback ? { description: a.cashback.description, amount: a.cashback.amount.valueInBaseUnits } : null,
    note: a.note?.text ?? null,
    by: a.performingCustomer?.displayName ?? null,
    category: ref('category', 'categories'),
    transferAccount: ref('transferAccount', 'accounts'),
  };
}

/**
 * @typedef {object} Transaction
 * @property {string} id
 * @property {'HELD'|'SETTLED'} status
 * @property {string} createdAt when it was made: the day it was paid
 * @property {string|null} settledAt
 * @property {number} amount cents, negative for money out
 * @property {string} description Up's cleaned name for the merchant or person
 * @property {string|null} rawText the merchant's own text
 * @property {string|null} by the customer who made it, whose card it was on a joint account
 * @property {string|null} message a payment's or transfer's message, its reference included
 * @property {{currencyCode: string, value: string}|null} foreign
 * @property {{description: string, amount: number}|null} cashback paid back instantly, in cents
 * @property {string|null} note the owner's own note, for Up High subscribers
 * @property {string|null} category Up's category ID
 * @property {string|null} transferAccount the other of the owner's accounts, for a transfer between them
 */

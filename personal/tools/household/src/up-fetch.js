// up-fetch: each fed partner's settled Up transactions, read with their own
// token and written where the household job imports them
// (docs/06-household.md, section 11). The image's second entrypoint, run by
// scripts/household.sh before the job, on personal_direct alone. It holds
// the Up tokens and never Actual's, and never loads the budget engine.
//
// Each run reads the last WINDOW_DAYS, and once a day LONG_WINDOW_DAYS, never
// before the partner's cut-over date, and writes one feed file per partner:
// FEEDS/<A|B>/up-<time>-<random>.json, mode 0600, made whole under another
// name and then renamed, so the job never reads half of one. Reading the same
// days again costs nothing: the job imports each transaction by Up's ID.
//
// Exit 0 when every partner was read, or when Up has been out of reach for
// less than STALE_HOURS since the last read; 1 on any other failure; 2 when
// the configuration cannot work. Every line printed is a count, a date or a
// name the household chose.

import fs from 'node:fs';
import path from 'node:path';
import { randomBytes } from 'node:crypto';
import * as log from './log.js';
import { ConfigError, readFetchConfig } from './config.js';
import { UpError, client } from './up.js';
import { localDay } from './day.js';

const HOUR = 3_600_000;
const DAY = 24 * HOUR;
/** Days read on every run: a hold settling late is still within them. */
export const WINDOW_DAYS = 30;
/** Days read once a day, for a transaction settling later still. */
export const LONG_WINDOW_DAYS = 90;
/** Up out of reach for longer than this fails the run, which then alerts. */
export const STALE_HOURS = 2;

function readState(dir) {
  try {
    const state = JSON.parse(fs.readFileSync(path.join(dir, '.state.json'), 'utf8'));
    return state && typeof state === 'object' ? state : {};
  } catch {
    return {};
  }
}

function writeWhole(file, value) {
  const part = path.join(path.dirname(file), `.${path.basename(file)}.${randomBytes(4).toString('hex')}.part`);
  try {
    fs.writeFileSync(part, JSON.stringify(value), { mode: 0o600, flag: 'wx' });
    fs.renameSync(part, file);
  } catch (e) {
    // A full disk, say: no half-written file is left behind.
    fs.rmSync(part, { force: true });
    throw e;
  }
}

const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;

async function fetchPartner(config, p, dir, state) {
  const now = Date.now();
  const long = !(Date.parse(state.lastLong) > now - DAY);
  const start = localDay(now - (long ? LONG_WINDOW_DAYS : WINDOW_DAYS) * DAY);
  const from = start > p.since ? start : p.since;
  // From the start of that day where the household lives.
  const since = new Date(`${from}T00:00:00`).toISOString();

  const up = client(config.apiURL, p.token);
  const named = new Map();
  for (const a of await up.accounts()) named.set(a.name, named.has(a.name) ? null : a);
  const wrong = [];
  for (const name of p.accounts.keys()) {
    if (!named.has(name)) wrong.push(`has no account named ${name}`);
    else if (named.get(name) === null) wrong.push(`has two accounts named ${name}, so rename one in the Up app`);
  }
  if (wrong.length) {
    throw new Error(`${p.name}'s Up ${wrong.join(', and ')}: its accounts are ${[...named.keys()].join(', ')} (HOUSEHOLD_${p.key}_UP_ACCOUNTS)`);
  }

  const feed = { version: 1, partner: p.key, fetchedAt: new Date(now).toISOString(), from, accounts: [] };
  let settled = 0;
  let held = 0;
  for (const name of p.accounts.keys()) {
    const account = named.get(name);
    const transactions = await up.transactions(account.id, { status: 'SETTLED', since });
    // Every hold, whatever its age: Up's balance counts them, and the job
    // compares a balance without them with Actual's.
    const holds = await up.transactions(account.id, { status: 'HELD' });
    settled += transactions.length;
    held += holds.length;
    feed.accounts.push({
      up: name,
      upId: account.id,
      settledBalance: account.balance - holds.reduce((sum, t) => sum + t.amount, 0),
      transactions,
    });
  }
  const stamp = feed.fetchedAt.replace(/\.\d+Z$/, 'Z').replace(/[-:]/g, '');
  writeWhole(path.join(dir, `up-${stamp}-${randomBytes(4).toString('hex')}.json`), feed);
  writeWhole(path.join(dir, '.state.json'), { lastOk: feed.fetchedAt, lastLong: long ? feed.fetchedAt : state.lastLong });
  log.ok(`${p.name}'s Up: ${plural(feed.accounts.length, 'account')} read, ${plural(settled, 'settled transaction')} from ${from}`
    + `${long ? ' (the daily long read)' : ''}, ${held} still held for a later run`);
}

function report(p, e, state) {
  if (e instanceof UpError && e.status === 401) {
    log.fail(`Up refused HOUSEHOLD_${p.key}_UP_TOKEN, ${p.name}'s: make a new token in the Up app and put it in .env (docs/06-household.md, section 11)`);
  } else if (e instanceof UpError && e.transient) {
    const lastOk = Date.parse(state.lastOk);
    if (lastOk > Date.now() - STALE_HOURS * HOUR) {
      log.note(`Up did not answer for ${p.name} (${e.message}); the next run tries again`);
    } else {
      log.fail(`Up has not answered for ${p.name} since ${Number.isNaN(lastOk) ? 'this feed began' : state.lastOk} (${e.message})`);
    }
  } else {
    log.fail(e instanceof UpError ? `${p.name}'s Up feed: ${e.message}` : e?.message || String(e));
  }
}

async function main() {
  let config;
  try {
    config = readFetchConfig();
  } catch (e) {
    if (!(e instanceof ConfigError)) throw e;
    for (const line of e.message.split('\n')) log.fail(line);
    return 2;
  }
  for (const p of config.partners) {
    const dir = path.join(config.feedsDir, p.key);
    let state = {};
    try {
      fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
      state = readState(dir);
      await fetchPartner(config, p, dir, state);
    } catch (e) {
      report(p, e, state);
    }
  }
  return log.failureCount() ? 1 : 0;
}

// Exits explicitly, as main.js does, so no handle keeps a timer's run alive.
process.exit(await main());

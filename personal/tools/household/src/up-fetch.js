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
// Each partner's file also names which of the accounts their token sees are
// joint, as 2Up is, and which are their own, so the job knows money moved
// into a joint account from money spent.
//
// The joint accounts HOUSEHOLD_JOINT_UP_ACCOUNTS names, such as 2Up, are
// read once, with the first partner's token that sees them, A's before B's,
// into FEEDS/J, for the joint budget, with each partner's own account IDs,
// so the job can say whose money came in. Either partner's token is enough,
// so one revoked holds the joint feed up for nobody.
//
// Exit 0 when every partner was read, or when Up has been out of reach for
// less than STALE_HOURS since the last read, 1 on any other failure, 2 when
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

/** The days a run reads, from the last read's state and the cut-over date. */
function window(state, cutOver) {
  const now = Date.now();
  const long = !(Date.parse(state.lastLong) > now - DAY);
  const start = localDay(now - (long ? LONG_WINDOW_DAYS : WINDOW_DAYS) * DAY);
  const from = start > cutOver ? start : cutOver;
  // From the start of that day where the household lives.
  return { now, long, from, since: new Date(`${from}T00:00:00`).toISOString() };
}

/**
 * The accounts a feed names, found in a token's list by their names.
 * @param {Array<{name: string, joint: boolean}>} list
 * @param {Iterable<string>} names
 * @param {boolean} joint whether each must be a joint account: a partner's
 *   own map may name one too, which then feeds their budget alone
 * @returns {{named: Map<string, object|null>, wrong: string[]}}
 */
function pick(list, names, joint) {
  const named = new Map();
  for (const a of list.filter((x) => !joint || x.joint)) named.set(a.name, named.has(a.name) ? null : a);
  const wrong = [];
  for (const name of names) {
    if (!named.has(name)) {
      const other = list.find((x) => x.name === name);
      wrong.push(other ? `has ${name}, but not as a joint account` : `has no account named ${name}`);
    } else if (named.get(name) === null) {
      wrong.push(`has two accounts named ${name}, so rename one in the Up app`);
    }
  }
  return { named, wrong };
}

async function fetchPartner(config, p, dir, state, lists) {
  const up = client(config.apiURL, p.token);
  const list = await up.accounts();
  lists[p.key] = list;
  // A token given only to read the joint accounts feeds no budget of its own.
  if (!p.accounts.size) return;
  const { now, long, from, since } = window(state, p.since);
  const { named, wrong } = pick(list, p.accounts.keys(), false);
  if (wrong.length) {
    throw new Error(`${p.name}'s Up ${wrong.join(', and ')}: its accounts are ${[...new Set(list.map((x) => x.name))].join(', ')} (HOUSEHOLD_${p.key}_UP_ACCOUNTS)`);
  }

  const feed = {
    version: 1,
    partner: p.key,
    fetchedAt: new Date(now).toISOString(),
    from,
    accounts: [],
    joint: list.filter((x) => x.joint).map((x) => x.id),
    own: list.filter((x) => !x.joint).map((x) => x.id),
  };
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

async function fetchJoint(config, dir, state, lists) {
  const j = config.joint;
  const { now, long, from, since } = window(state, j.since);
  const refusals = [];
  for (const p of config.partners.filter((x) => x.token)) {
    let list;
    let up;
    try {
      up = client(config.apiURL, p.token);
      list = lists[p.key] ?? await up.accounts();
    } catch (e) {
      refusals.push(e);
      continue;
    }
    lists[p.key] = list;
    const { named, wrong } = pick(list, j.accounts.keys(), true);
    if (wrong.length) {
      refusals.push(new Error(`${p.name}'s Up ${wrong.join(', and ')}`));
      continue;
    }
    const feed = {
      version: 1,
      partner: 'J',
      fetchedAt: new Date(now).toISOString(),
      from,
      accounts: [],
      // Each partner's own accounts, as far as their tokens were read, so
      // the job can name whose money came in.
      partners: Object.fromEntries(Object.entries(lists).map(([key, l]) => [key, l.filter((x) => !x.joint).map((x) => x.id)])),
    };
    let settled = 0;
    let held = 0;
    try {
      for (const name of j.accounts.keys()) {
        const account = named.get(name);
        const transactions = await up.transactions(account.id, { status: 'SETTLED', since });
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
    } catch (e) {
      refusals.push(e);
      continue;
    }
    const stamp = feed.fetchedAt.replace(/\.\d+Z$/, 'Z').replace(/[-:]/g, '');
    writeWhole(path.join(dir, `up-${stamp}-${randomBytes(4).toString('hex')}.json`), feed);
    writeWhole(path.join(dir, '.state.json'), { lastOk: feed.fetchedAt, lastLong: long ? feed.fetchedAt : state.lastLong });
    log.ok(`The joint accounts, read with ${p.name}'s token: ${plural(feed.accounts.length, 'account')}, `
      + `${plural(settled, 'settled transaction')} from ${from}${long ? ' (the daily long read)' : ''}, ${held} still held for a later run`);
    return;
  }
  // Every token tried failed: the last transient failure decides whether
  // this is a note or a failure, as for a partner.
  const transient = refusals.find((e) => e instanceof UpError && e.transient);
  if (transient && refusals.every((e) => e instanceof UpError && e.transient)) throw transient;
  throw new Error(`No Up token read the joint accounts (HOUSEHOLD_JOINT_UP_ACCOUNTS): ${refusals.map((e) => e.message).join('. ') || 'none is set'}`);
}

function report(p, e, state) {
  if (e instanceof UpError && e.status === 401 && p.key !== 'J') {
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
  const lists = {};
  for (const p of config.partners) {
    const dir = path.join(config.feedsDir, p.key);
    let state = {};
    try {
      fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
      state = readState(dir);
      await fetchPartner(config, p, dir, state, lists);
    } catch (e) {
      report(p, e, state);
    }
  }
  if (config.joint) {
    const dir = path.join(config.feedsDir, 'J');
    let state = {};
    try {
      fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
      state = readState(dir);
      await fetchJoint(config, dir, state, lists);
    } catch (e) {
      report(config.joint, e, state);
    }
  }
  return log.failureCount() ? 1 : 0;
}

// Exits explicitly, as main.js does, so no handle keeps a timer's run alive.
process.exit(await main());

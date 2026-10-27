// feeds [--dry-run]: each fed partner's Up transactions, as up-fetch wrote
// them, imported into that partner's own budget (docs/06-household.md,
// section 11). The mirror runs this first while HOUSEHOLD_UP is true.
//
// Settled transactions alone, each once: a row whose Up ID the account
// holds already, deleted or not, is never imported again. Actual's import
// would match it by that ID and keep its amount and date (reconcileTransactions
// at @actual-app/api 26.10.0), so a hold imported at one amount would keep
// it after settling at another, and a shared purchase's lines would no
// longer add up (P3); and it would fill in what the row lacks, as a split
// purchase's category, which Actual shows on its lines and never on the
// purchase, written again on every run. Each side of a transfer between two
// of the partner's fed accounts carries the other account's transfer payee:
// the first side imported makes the other, and the second is matched to it
// by Actual's own import, which gives it its ID. A row typed by hand is
// matched the same way, by amount within a week, and so would a split's
// line be: each line an import could meet is given an import ID first, as
// the mirror gives the lines of shares (ledger.js).
//
// A file is deleted once its transactions are in and synced, and kept,
// failing the run, while they are not; a file is a trust boundary, read here
// as strictly as up-fetch read Up. Every line printed is a count, a date or
// a name the household chose.

import fs from 'node:fs';
import path from 'node:path';
import * as log from './log.js';
import { api, openBudget, query, sync, writeTransactions } from './actual.js';
import { localDay } from './day.js';
import { lineStamps } from './ledger.js';

const FILE = /^up-\d{8}T\d{6}Z-[0-9a-f]{8}\.json$/;
// Actual's import matches a row to one a week either side of it
// (matchTransactions, @actual-app/api 26.10.0).
const MATCH_DAYS = 7;

const isString = (v) => typeof v === 'string';
const stringOrNull = (v) => v === null || typeof v === 'string';

function isTransaction(t) {
  return Boolean(t) && isString(t.id) && t.id !== '' && (t.status === 'SETTLED' || t.status === 'HELD')
    && isString(t.createdAt) && !Number.isNaN(Date.parse(t.createdAt)) && Number.isSafeInteger(t.amount)
    && isString(t.description) && stringOrNull(t.rawText) && stringOrNull(t.message) && stringOrNull(t.note)
    && stringOrNull(t.category) && stringOrNull(t.transferAccount)
    && (t.foreign === null || (Boolean(t.foreign) && isString(t.foreign.currencyCode) && isString(t.foreign.value)))
    && (t.cashback === null || (Boolean(t.cashback) && isString(t.cashback.description) && Number.isSafeInteger(t.cashback.amount)));
}

/**
 * One feed file, checked.
 * @param {string} file
 * @param {string} key the partner's, A or B
 */
export function readFeed(file, key) {
  const name = path.basename(file);
  let feed;
  try {
    feed = JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch (e) {
    throw new Error(`${name} cannot be read as a feed (${e.code || 'not JSON'})`);
  }
  const bad = (what) => new Error(`${name} is not a feed this job reads, at ${what}`);
  if (feed?.version !== 1) throw bad('version');
  if (feed.partner !== key) throw bad('partner');
  if (!Array.isArray(feed.accounts)) throw bad('accounts');
  feed.accounts.forEach((a, i) => {
    if (!a || !isString(a.up) || !isString(a.upId) || !Number.isSafeInteger(a.settledBalance) || !Array.isArray(a.transactions)) {
      throw bad(`accounts[${i}]`);
    }
    a.transactions.forEach((t, j) => {
      if (!isTransaction(t)) throw bad(`accounts[${i}].transactions[${j}]`);
    });
  });
  return feed;
}

/**
 * The rows one Up transaction becomes: itself, and a cashback paid back
 * against it, which Up reports inside the purchase and pays in as money of
 * its own.
 * @param {import('./up.js').Transaction} t
 * @param {{date: string, payee: string|null, tags: boolean}} options
 *   payee: the transfer payee of the partner's other fed account, for a transfer between them
 */
export function rowsOf(t, { date, payee, tags }) {
  const foreign = t.foreign ? `${t.foreign.currencyCode} ${t.foreign.value.replace(/^-/, '')}` : null;
  const notes = [t.note, t.message, foreign, tags && t.category ? `#up-${t.category}` : null].filter(Boolean).join(' · ');
  const row = {
    date,
    amount: t.amount,
    imported_id: `up:${t.id}`,
    // Rule T looks here for the settlement reference, which Up keeps in a
    // payment's or a transfer's message.
    imported_payee: [t.rawText || t.description, t.message].filter(Boolean).join(' '),
    cleared: true,
  };
  if (payee) row.payee = payee;
  else row.payee_name = t.description || t.rawText || 'Up';
  if (notes) row.notes = notes;
  const rows = [row];
  if (t.cashback) {
    rows.push({
      date,
      amount: t.cashback.amount,
      imported_id: `up:${t.id}:cashback`,
      payee_name: t.cashback.description || 'Up cashback',
      imported_payee: t.cashback.description,
      cleared: true,
    });
  }
  return rows;
}

const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;

/**
 * The Up IDs an account holds, on its deleted rows too, and on split
 * purchases, which the query leaves out unless asked for all.
 * @param {string} accountId
 */
async function knownIds(accountId) {
  const { data } = await api.aqlQuery(api.q('transactions').filter({ account: accountId, imported_id: { $ne: null } })
    .select(['imported_id']).options({ splits: 'all' }).withDead());
  return new Set(data.map((t) => t.imported_id).filter((id) => id.startsWith('up:')));
}

/**
 * The unstamped lines of an account's splits that an import of rows dated
 * from `first` on could match, each with its import ID (ledger.js,
 * lineStamps): a split made by hand, or one rule S made since the mirror
 * last stamped them, or with the mirror off.
 * @param {string} accountId
 * @param {string} first the earliest row's date
 */
async function looseLines(accountId, first) {
  const from = new Date(Date.parse(`${first}T00:00:00Z`) - MATCH_DAYS * 86_400_000).toISOString().slice(0, 10);
  const loose = await query({ account: accountId, parent_id: { $ne: null }, imported_id: null, date: { $gte: from } }, ['parent_id']);
  const ids = [...new Set(loose.map((l) => l.parent_id))];
  if (!ids.length) return [];
  const parents = await query({ id: { $oneof: ids } }, ['id', 'imported_id']);
  const lines = await query({ parent_id: { $oneof: ids } }, ['id', 'parent_id', 'sort_order', 'imported_id']);
  return parents.flatMap((parent) => lineStamps(parent, lines.filter((l) => l.parent_id === parent.id)));
}

/**
 * Imports every fed partner's waiting files; one partner's failure is
 * reported and the other's import goes on.
 * @param {{feedsDir: string, upTags: boolean, partners: import('./config.js').Partner[]}} config
 * @param {{dryRun: boolean}} options
 */
export async function importFeeds(config, { dryRun }) {
  for (const p of config.partners) {
    if (!p.up) continue;
    try {
      await importPartner(config, p, { dryRun });
    } catch (e) {
      log.fail(`${p.name}'s Up feed: ${e?.message || e}`);
    }
  }
}

async function importPartner(config, p, { dryRun }) {
  const dir = path.join(config.feedsDir, p.key);
  let names = [];
  try {
    names = fs.readdirSync(dir).filter((f) => FILE.test(f)).sort();
  } catch (e) {
    if (e.code !== 'ENOENT') throw e;
  }
  if (!names.length) {
    log.ok(`${p.name}'s Up feed: nothing new to import`);
    return;
  }
  const feeds = names.map((n) => readFeed(path.join(dir, n), p.key));

  await openBudget(p.budget, p.e2ePassword);
  const open = (await api.getAccounts()).filter((x) => !x.closed);
  const fed = new Map();
  for (const [upName, actualName] of p.up.accounts) {
    const account = open.find((x) => x.name === actualName);
    if (!account) throw new Error(`the budget "${p.budget}" has no open account ${actualName} for Up's ${upName} (HOUSEHOLD_${p.key}_UP_ACCOUNTS)`);
    fed.set(upName, account);
  }
  const transferPayee = new Map((await api.getPayees()).filter((x) => x.transfer_acct).map((x) => [x.transfer_acct, x.id]));
  const byUpId = new Map();
  for (const feed of feeds) for (const a of feed.accounts) if (fed.has(a.up)) byUpId.set(a.upId, fed.get(a.up));

  // Each transaction once per account, the newest file's copy winning.
  const rows = new Map();
  const dropped = new Set();
  for (const feed of feeds) {
    for (const a of feed.accounts) {
      const account = fed.get(a.up);
      if (!account) {
        dropped.add(a.up);
        continue;
      }
      if (!rows.has(account.id)) rows.set(account.id, new Map());
      for (const t of a.transactions) {
        if (t.status !== 'SETTLED') continue;
        const date = localDay(t.createdAt);
        if (date < p.up.since) continue;
        const other = t.transferAccount ? byUpId.get(t.transferAccount) : null;
        const payee = other && other.id !== account.id ? transferPayee.get(other.id) ?? null : null;
        for (const row of rowsOf(t, { date, payee, tags: config.upTags })) rows.get(account.id).set(row.imported_id, row);
      }
    }
  }
  if (dropped.size) {
    log.note(`${p.name}'s Up feed holds ${[...dropped].join(', ')}, no longer in HOUSEHOLD_${p.key}_UP_ACCOUNTS: left out`);
  }

  // In the order HOUSEHOLD_<X>_UP_ACCOUNTS lists them, so that a transfer's
  // two sides always meet the same way round. A dry run stamps no line and
  // makes no transfer, so it may count as a match what the run adds, and
  // the reverse.
  for (const account of fed.values()) {
    const known = await knownIds(account.id);
    const list = [...(rows.get(account.id)?.values() ?? [])].filter((row) => !known.has(row.imported_id));
    if (!list.length) {
      log.ok(`${p.name}'s ${account.name}: nothing new from Up`);
      continue;
    }
    const stamps = await looseLines(account.id, list.reduce((min, row) => (row.date < min ? row.date : min), list[0].date));
    if (stamps.length) {
      const lines = `${plural(stamps.length, 'split line')} an import ID, so that no row of Up's merges into ${stamps.length === 1 ? 'it' : 'them'}`;
      if (dryRun) {
        log.note(`${p.name}'s ${account.name}: would give ${lines}`);
      } else {
        await writeTransactions({ updated: stamps });
        log.set(`${p.name}'s ${account.name}: gave ${lines}`);
      }
    }
    const r = await api.importTransactions(account.id, list, {
      defaultCleared: true,
      reimportDeleted: false,
      dryRun,
      payeeNameNormalization: 'original',
    });
    if (r.errors?.length) throw new Error(`Actual refused ${plural(r.errors.length, 'transaction')} for ${account.name}`);
    // By Up's rows: r.added counts a split's lines as rows of their own.
    // Matched to a reconciled row, one is left out, and tried again.
    const matched = r.updatedPreview.filter((x) => x.existing).length;
    const added = list.length - r.updatedPreview.length;
    if (dryRun) log.note(`${p.name}'s ${account.name}: would add ${added}, and match ${matched} to rows already there`);
    else if (added + matched) log.set(`${p.name}'s ${account.name}: ${plural(added, 'transaction')} added from Up, ${matched} matched to rows already there`);
    else log.ok(`${p.name}'s ${account.name}: nothing new from Up`);
  }
  if (dryRun) return;
  await sync();

  // The newest file's balances, without the holds that are not yet in.
  const differ = [];
  for (const a of feeds[feeds.length - 1].accounts) {
    const account = fed.get(a.up);
    if (account && (await api.getAccountBalance(account.id)) !== a.settledBalance) differ.push(account.name);
  }
  if (differ.length) {
    log.note(`${p.name}'s ${differ.join(', ')}: the balance in Actual differs from Up's without its holds, so a transaction is`
      + ` missing, doubled, or from before HOUSEHOLD_${p.key}_UP_SINCE and never entered (docs/06-household.md, section 11)`);
  } else {
    log.ok(`${p.name}'s fed accounts hold Up's balances, without its holds`);
  }
  for (const n of names) {
    try {
      fs.unlinkSync(path.join(dir, n));
    } catch (e) {
      if (e.code !== 'ENOENT') throw e;
    }
  }
}

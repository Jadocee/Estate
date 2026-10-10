// The job's configuration, from the environment Compose gives it out of .env
// (stacks/budget.yaml). Every value is checked before anything connects, and
// every problem is named at once, so one look at .env fixes them all.

import fs from 'node:fs';
import path from 'node:path';

/** The category group whose purchases are split between the two. */
export const SHARED_GROUP = 'Shared';
/** The tag that makes a purchase wholly the partner's. Lower case: rules match tags in any case. */
export const THEIRS_TAG = '#theirs';

/** A configuration that cannot work; main.js prints it and exits 2. */
export class ConfigError extends Error {}

// A real day as YYYY-MM-DD: Date.parse takes 2026-02-30 as 2 March.
const isDate = (s) => /^\d{4}-\d{2}-\d{2}$/.test(s) && !Number.isNaN(Date.parse(s)) && new Date(s).toISOString().startsWith(s);

// What each command needs. Every command opens both budgets by name with the
// bot's token; converge also builds the rules, which name the accounts, the
// split and the settlement text; the mirror needs the day it starts from,
// and splits what the rules left whole on those accounts by that split.
const NEEDS = {
  converge: ['SPLIT', 'ACCOUNTS', 'SETTLE_MATCH'],
  mirror: ['SINCE', 'SPLIT', 'ACCOUNTS'],
  balance: [],
};

/**
 * Reads and checks the configuration a command needs.
 * @param {'converge'|'mirror'|'balance'} command
 * @param {NodeJS.ProcessEnv} env
 * @returns {{serverURL: string, dataDir: string, configDir: string, token: string,
 *   since: string|null, debug: boolean, partners: Array<Partner>}}
 * @throws {ConfigError} naming every missing or malformed value
 */
export function readConfig(command, env = process.env) {
  const problems = [];
  const needs = NEEDS[command];
  const get = (name) => (env[name] ?? '').trim();
  const need = (name) => {
    const value = get(name);
    if (!value) problems.push(`${name} is empty`);
    return value;
  };

  const serverURL = need('ACTUAL_SERVER_URL');
  if (serverURL && !/^https?:\/\/[^\s/]+/.test(serverURL)) problems.push(`ACTUAL_SERVER_URL=${serverURL} is not an http(s) URL`);
  const token = need('HOUSEHOLD_TOKEN');
  if (/\s/.test(token)) problems.push('HOUSEHOLD_TOKEN holds a space: copy the token alone');

  let since = null;
  if (needs.includes('SINCE')) {
    since = need('HOUSEHOLD_SINCE');
    if (since && !isDate(since)) problems.push(`HOUSEHOLD_SINCE=${since} is not a date as YYYY-MM-DD`);
  }

  let split = null;
  if (needs.includes('SPLIT')) {
    const raw = need('HOUSEHOLD_SPLIT');
    split = Number(raw);
    if (raw && !(/^\d{1,2}$/.test(raw) && split >= 1 && split <= 99)) {
      problems.push(`HOUSEHOLD_SPLIT=${raw} is not a whole percentage from 1 to 99`);
    }
  }

  const partners = ['A', 'B'].map((key) => {
    const p = { key, name: need(`HOUSEHOLD_${key}_NAME`), budget: need(`HOUSEHOLD_${key}_BUDGET`) };
    p.e2ePassword = env[`HOUSEHOLD_${key}_E2E_PASSWORD`] || undefined;
    if (p.name.length > 40) problems.push(`HOUSEHOLD_${key}_NAME is longer than 40 characters`);
    if (needs.includes('ACCOUNTS')) {
      const raw = need(`HOUSEHOLD_${key}_ACCOUNTS`);
      p.accounts = raw ? raw.split(',').map((s) => s.trim()) : [];
      if (p.accounts.some((s) => !s)) problems.push(`HOUSEHOLD_${key}_ACCOUNTS has an empty name between commas`);
      if (new Set(p.accounts).size !== p.accounts.length) problems.push(`HOUSEHOLD_${key}_ACCOUNTS names an account twice`);
    }
    if (needs.includes('SETTLE_MATCH')) {
      p.settleMatch = need(`HOUSEHOLD_${key}_SETTLE_MATCH`);
      // Matched anywhere in the bank's description, in any case: two letters
      // would turn ordinary purchases into settlements.
      if (p.settleMatch && p.settleMatch.length < 4) problems.push(`HOUSEHOLD_${key}_SETTLE_MATCH is shorter than 4 characters, which would match ordinary purchases`);
    }
    return p;
  });
  const [a, b] = partners;
  a.share = split;
  b.share = split === null ? null : 100 - split;
  a.other = b;
  b.other = a;
  if (a.name && b.name && a.name.toLowerCase() === b.name.toLowerCase()) problems.push('HOUSEHOLD_A_NAME and HOUSEHOLD_B_NAME are the same name');
  if (a.budget && a.budget === b.budget) problems.push('HOUSEHOLD_A_BUDGET and HOUSEHOLD_B_BUDGET name the same budget');
  for (const p of partners) {
    if (p.accounts?.includes(iouName(p))) problems.push(`HOUSEHOLD_${p.key}_ACCOUNTS lists ${iouName(p)}, the IOU account itself: shares would be split into it again`);
  }

  if (problems.length) throw new ConfigError(problems.join('\n'));
  return {
    serverURL,
    token,
    since,
    dataDir: get('HOUSEHOLD_DATA_DIR') || '/data',
    configDir: get('HOUSEHOLD_CONFIG_DIR') || '/config',
    debug: get('HOUSEHOLD_DEBUG') === '1',
    partners,
  };
}

/**
 * The account in a partner's budget that holds what the other owes them.
 * @param {Partner} p
 */
export function iouName(p) {
  return `IOU ${p.other.name}`;
}

/**
 * The Shared group's categories, one per line in categories.txt beside the
 * model (config/static/household in the repository).
 * @param {string} configDir
 * @returns {string[]}
 * @throws {ConfigError} when the file is missing, empty or repeats a name
 */
export function readCategories(configDir) {
  const file = path.join(configDir, 'categories.txt');
  let text;
  try {
    text = fs.readFileSync(file, 'utf8');
  } catch (e) {
    throw new ConfigError(`cannot read ${file}: ${e.code ?? e.message}`);
  }
  const names = text.split('\n').map((l) => l.trim()).filter((l) => l && !l.startsWith('#'));
  if (!names.length) throw new ConfigError(`${file} lists no category`);
  const twice = names.filter((n, i) => names.indexOf(n) !== i);
  if (twice.length) throw new ConfigError(`${file} lists ${twice[0]} twice`);
  return names;
}

/**
 * @typedef {object} Partner
 * @property {'A'|'B'} key
 * @property {string} name the name the notes and the other's IOU account use
 * @property {string} budget the budget's name in Actual
 * @property {string[]} [accounts] the real accounts shared purchases are paid from
 * @property {string} [settleMatch] text in a bank description that marks a settlement
 * @property {string|undefined} e2ePassword
 * @property {number|null} share this partner's percentage of a shared purchase
 * @property {Partner} other
 */

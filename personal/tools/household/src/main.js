// The household ledger's job (docs/06-household.md). The image's entrypoint:
//
//   converge             create what either budget lacks of the model, and
//                        put back the rules it owns
//   converge --check     report where either budget differs, change nothing
//   mirror               copy each partner's shares into the other's IOU
//                        account, then check the two agree. First, while
//                        HOUSEHOLD_UP is true, import the Up feed
//   mirror --dry-run     say what the mirror would change, change nothing
//   feeds                import what up-fetch wrote of each partner's Up
//                        transactions, and nothing else
//   feeds --dry-run      say what that would import, import nothing
//   balance              say who owes whom, and whether the two agree
//
// Exit 0 when all is well, 1 on any failure or difference, 2 when the
// configuration cannot work, 75 when another run holds the lock throughout.

import * as log from './log.js';
import { ConfigError, readCategories, readConfig } from './config.js';
import { LockBusy, acquireLock } from './lock.js';
import { connect, disconnect } from './actual.js';
import { converge } from './converge.js';
import { mirror } from './mirror.js';
import { importFeeds } from './feeds.js';
import { balance } from './balance.js';

const USAGE = 'usage: household converge [--check] | mirror [--dry-run] | feeds [--dry-run] | balance';
const FLAGS = { converge: ['--check'], mirror: ['--dry-run'], feeds: ['--dry-run'], balance: [] };

async function main(argv) {
  const [command, ...flags] = argv;
  if (!FLAGS[command] || flags.some((f) => !FLAGS[command].includes(f))) {
    process.stderr.write(`${USAGE}\n`);
    return 2;
  }
  let config;
  let categories;
  try {
    config = readConfig(command);
    if (command === 'converge') categories = readCategories(config.configDir);
  } catch (e) {
    if (!(e instanceof ConfigError)) throw e;
    for (const line of e.message.split('\n')) log.fail(line);
    return 2;
  }
  log.quietConsole(config.debug);

  try {
    await acquireLock(config.dataDir, {
      onWait: (since) => log.note(`another run has held the lock since ${since.toISOString()}; waiting up to five minutes`),
    });
  } catch (e) {
    if (!(e instanceof LockBusy)) throw e;
    log.fail(e.message);
    return 75;
  }

  try {
    await connect(config);
    const dryRun = flags.includes('--dry-run');
    if (command === 'converge') await converge(config, categories, { check: flags.includes('--check') });
    // The feed first, so the mirror splits and copies what it brought. A
    // feed that fails is reported, and the mirror runs all the same.
    if (command === 'feeds' || (command === 'mirror' && config.up)) await importFeeds(config, { dryRun });
    if (command === 'mirror') await mirror(config, { dryRun });
    if (command === 'balance') await balance(config);
  } catch (e) {
    // The message alone: the API's own errors name what failed, and a stack
    // says nothing a person can act on.
    log.fail(e?.message || String(e));
  } finally {
    try {
      await disconnect();
    } catch (e) {
      log.fail(`closing the budget: ${e?.message || e}`);
    }
  }
  return log.failureCount() ? 1 : 0;
}

// Exits explicitly: a handle the engine leaves open must not keep a timer's
// run alive past its work. Output to a pipe or a file is written
// synchronously on Linux, so none is lost.
process.exit(await main(process.argv.slice(2)));

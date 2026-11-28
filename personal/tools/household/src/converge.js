// converge [--check]: holds both budgets to the model. It creates what a budget
// lacks: the IOU account, on budget, the Shared group and the categories
// config/static/household/categories.txt lists, and rules S, G and T. It puts
// back a rule of its own that someone changed. It deletes nothing, and never
// touches a rule, account or category it did not make: anything in the way is
// reported for a person to settle, a rule of its own changed past recognising
// among it (model.js). --check reports the same and changes nothing, exiting
// non-zero on any difference.

import * as log from './log.js';
import { SHARED_GROUP, iouName } from './config.js';
import { api, openBudget, sync } from './actual.js';
import { KINDS, classify, desiredRules, differences } from './model.js';

/**
 * @param {{partners: import('./config.js').Partner[]}} config
 * @param {string[]} categories the Shared group's categories
 * @param {{check: boolean}} options
 */
export async function converge(config, categories, { check }) {
  const shared = {};
  for (const me of config.partners) {
    await openBudget(me.budget, me.e2ePassword);
    shared[me.key] = await convergeBudget(me, categories, check);
    if (!check) await sync();
  }
  // The mirror maps a share's category to the other budget's by name, so a
  // share in a category only one budget has arrives uncategorised, for its
  // owner to set.
  const [a, b] = config.partners;
  for (const [p, q] of [[a, b], [b, a]]) {
    const only = shared[p.key].filter((n) => !shared[q.key].includes(n));
    if (only.length) log.note(`${SHARED_GROUP} has ${only.join(', ')} in ${p.name}'s budget only: ${q.name}'s copies of those shares arrive uncategorised`);
  }
}

/**
 * Converges the open budget, one partner's.
 * @returns {Promise<string[]>} the Shared group's category names afterwards
 */
async function convergeBudget(me, categories, check) {
  const where = `${me.name}'s budget`;
  const failedBefore = log.failureCount();
  let changed = 0;
  const made = (what) => {
    changed += 1;
    log.set(`${where}: ${what}`);
  };

  // The IOU account: on budget, so a transfer to it from a real account
  // needs no category and moves no money out of the budget, and a share the
  // other paid can carry one (docs/06-household.md, section 1).
  const accounts = await api.getAccounts();
  let iou = accounts.find((x) => x.name === iouName(me));
  if (!iou && check) {
    log.fail(`${where} has no account ${iouName(me)}: make household`);
  } else if (!iou) {
    await api.createAccount({ name: iouName(me), offbudget: false }, 0);
    iou = (await api.getAccounts()).find((x) => x.name === iouName(me));
    made(`created the account ${iouName(me)}, on budget`);
  } else if (iou.offbudget) {
    log.fail(`${where}: ${iouName(me)} is off budget, which the model cannot use: close it in Actual, rename it, and run make household for a new one`);
    iou = null;
  } else if (iou.closed) {
    log.fail(`${where}: ${iouName(me)} is closed: reopen it in Actual`);
    iou = null;
  }

  const accountIds = [];
  for (const name of me.accounts) {
    const real = accounts.find((x) => x.name === name);
    if (real) accountIds.push(real.id);
    else log.fail(`${where} has no account named ${name}, which HOUSEHOLD_${me.key}_ACCOUNTS lists`);
  }

  // The group and its categories. A listed category that lives in another
  // group is the household's choice to keep it personal, and stays there.
  let group = (await api.getCategoryGroups()).find((g) => g.name === SHARED_GROUP && !g.is_income);
  if (!group && check) {
    log.fail(`${where} has no category group ${SHARED_GROUP}: make household`);
  } else if (!group) {
    await api.createCategoryGroup({ name: SHARED_GROUP });
    group = (await api.getCategoryGroups()).find((g) => g.name === SHARED_GROUP && !g.is_income);
    made(`created the category group ${SHARED_GROUP}`);
  }
  if (group) {
    const all = await api.getCategories();
    const inGroup = new Set(all.filter((c) => c.group_id === group.id).map((c) => c.name));
    const missing = [];
    for (const name of categories.filter((n) => !inGroup.has(n))) {
      const elsewhere = all.find((c) => c.name === name);
      if (elsewhere) log.note(`${where}: ${name} is outside ${SHARED_GROUP}, so purchases in it are not shared; move it in Actual if they should be`);
      else missing.push(name);
    }
    if (missing.length && check) log.fail(`${where}: ${SHARED_GROUP} lacks ${missing.join(', ')}: make household`);
    else if (missing.length) {
      for (const name of missing) await api.createCategory({ name, group_id: group.id });
      made(`created ${missing.length} ${missing.length === 1 ? 'category' : 'categories'} in ${SHARED_GROUP}: ${missing.join(', ')}`);
    }
  }

  if (iou && group && accountIds.length === me.accounts.length) changed += await convergeRules(me, where, { iou, group, accountIds }, check);
  else log.note(`${where}: the rules were not checked, as what they name is missing`);

  if (changed === 0 && log.failureCount() === failedBefore) {
    log.ok(`${where}: ${iouName(me)}, the ${SHARED_GROUP} group and rules S, G and T are as the model has them`);
  }
  return group ? (await api.getCategories()).filter((c) => c.group_id === group.id).map((c) => c.name) : [];
}

async function convergeRules(me, where, { iou, group, accountIds }, check) {
  let changed = 0;
  const payees = await api.getPayees();
  const transferAccount = new Map(payees.filter((p) => p.transfer_acct).map((p) => [p.id, p.transfer_acct]));
  const iouPayee = payees.find((p) => p.transfer_acct === iou.id);
  const want = desiredRules({
    groupId: group.id,
    accountIds,
    iouPayeeId: iouPayee.id,
    share: me.share,
    otherName: me.other.name,
    settleMatch: me.settleMatch,
  });
  const found = classify(await api.getRules(), transferAccount, iou.id);

  // Another rule that splits into a transfer would fight S or G over the
  // same purchase, and two split rules on one transaction corrupt its lines.
  // Creating S or G beside one would make that certain, so neither is.
  for (const rule of found.stray) {
    log.fail(`${where}: rule ${rule.id} splits purchases into a transfer and is not one of the household's: two split rules on one purchase corrupt it (docs/06-household.md, section 7): delete it in Actual`);
  }
  // A rule that does what T does without being T: T changed past recognising,
  // or one of the household's own. Beside T it is named. With no T, T is not
  // made beside it, as S and G are not beside a stray, since the two would
  // both take every settlement.
  for (const rule of found.nearT) {
    const what = `${where}: rule ${rule.id} makes whole transactions transfers with ${iouName(me)}, and is not ${KINDS.T} as the model has it`;
    if (found.T.length) log.note(`${what}: if it is a copy of T that someone changed, delete it in Actual`);
    else log.fail(`${what}: if it is T, changed, delete it in Actual, and make household makes T again`);
  }
  for (const kind of ['S', 'G', 'T']) {
    const have = found[kind];
    if (found.stray.length && kind !== 'T') continue;
    if (kind === 'T' && !have.length && found.nearT.length) continue;
    if (have.length > 1) {
      log.fail(`${where}: ${have.length} rules each look like ${KINDS[kind]} (${have.map((r) => r.id).join(', ')}): delete all but one in Actual`);
    } else if (have.length === 0 && check) {
      log.fail(`${where} lacks ${KINDS[kind]}: make household`);
    } else if (have.length === 0) {
      await api.createRule(want[kind]);
      changed += 1;
      log.set(`${where}: created ${KINDS[kind]}`);
    } else {
      const differ = differences(have[0], want[kind]);
      if (!differ.length) continue;
      if (check) {
        log.fail(`${where}: ${KINDS[kind]} differs from the model in ${differ.join(', ')}: make household`);
      } else {
        await api.updateRule({ ...want[kind], id: have[0].id });
        changed += 1;
        log.set(`${where}: put back ${KINDS[kind]}, which differed in ${differ.join(', ')}`);
      }
    }
  }
  return changed;
}

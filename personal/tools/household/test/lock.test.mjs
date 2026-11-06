// The lock, in-process and quick: held, refused, released, and taken over
// from a run killed without releasing it.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { LockBusy, acquireLock } from '../src/lock.js';

test('a held lock refuses a second holder until it is released', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'household-lock-'));
  try {
    const release = await acquireLock(dir);
    let waited = false;
    await assert.rejects(acquireLock(dir, { waitMs: 1500, onWait: () => { waited = true; } }), LockBusy);
    assert.ok(waited, 'the second run said it was waiting');
    release();
    assert.equal(fs.existsSync(path.join(dir, 'household.lock')), false);
    (await acquireLock(dir, { waitMs: 0 }))();
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('a lock no run has touched for the stale period is taken over, by one run only', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'household-lock-'));
  try {
    const file = path.join(dir, 'household.lock');
    fs.writeFileSync(file, 'a run killed outright');
    const old = new Date(Date.now() - 10_000);
    fs.utimesSync(file, old, old);
    const results = await Promise.allSettled([
      acquireLock(dir, { waitMs: 0, staleMs: 5_000 }),
      acquireLock(dir, { waitMs: 0, staleMs: 5_000 }),
    ]);
    assert.equal(results.filter((r) => r.status === 'fulfilled').length, 1, 'exactly one run holds it');
    assert.ok(results.find((r) => r.status === 'rejected').reason instanceof LockBusy);
    results.find((r) => r.status === 'fulfilled').value();
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('a live holder keeps its lock fresh past the stale period', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'household-lock-'));
  try {
    const release = await acquireLock(dir, { staleMs: 800 });
    await new Promise((r) => setTimeout(r, 1500));
    await assert.rejects(acquireLock(dir, { waitMs: 0, staleMs: 800 }), LockBusy);
    release();
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

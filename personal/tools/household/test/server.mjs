// A throwaway actual-server for the tests, at the version the lock file pins
// the API to, hardened as the stack runs it, on a loopback port of its own.
// Signed in by password: a test server has no Authentik, and a session token
// from a password sign-in is the same kind of token actual-bot's is.

import { execFileSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { setTimeout as sleep } from 'node:timers/promises';

const version = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8')).dependencies['@actual-app/api'];

/** The server image the tests use: the stack's own pin, unless overridden. */
export const IMAGE = process.env.HOUSEHOLD_TEST_SERVER_IMAGE || `docker.io/actualbudget/actual-server:${version}`;

const docker = (...args) => execFileSync('docker', args, { encoding: 'utf8' }).trim();

/**
 * Starts the server and signs in.
 * @param {string} prefix the container's name starts with this
 * @returns {Promise<{name: string, url: string, token: string, stop: () => void}>}
 */
export async function startServer(prefix) {
  const name = `${prefix}-${process.pid}-${Date.now().toString(36)}`;
  docker('run', '-d', '--name', name, '--user', '1001:1001', '--read-only',
    '--tmpfs', '/data:rw,uid=1001,gid=1001,mode=0700', '--cap-drop', 'ALL',
    '--security-opt', 'no-new-privileges:true', '-e', 'ACTUAL_HOSTNAME=0.0.0.0',
    '-p', '127.0.0.1::5006', IMAGE);
  const stop = () => {
    try {
      docker('rm', '-f', '-v', name);
    } catch {
      // Already gone.
    }
  };
  try {
    const port = docker('port', name, '5006/tcp').split('\n')[0].split(':').pop();
    const url = `http://127.0.0.1:${port}`;
    const deadline = Date.now() + 60_000;
    for (;;) {
      try {
        if ((await (await fetch(`${url}/health`)).json()).status === 'UP') break;
      } catch {
        // Not listening yet.
      }
      if (Date.now() > deadline) throw new Error(`${name} did not report UP within a minute`);
      await sleep(500);
    }
    const response = await fetch(`${url}/account/bootstrap`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ password: randomBytes(18).toString('base64url') }),
    });
    const body = await response.json();
    if (body.status !== 'ok') throw new Error(`bootstrap refused: ${JSON.stringify(body)}`);
    return { name, url, token: body.data.token, stop };
  } catch (e) {
    stop();
    throw e;
  }
}

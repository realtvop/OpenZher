import assert from 'node:assert/strict';
import { timingSafeEqual } from 'node:crypto';
import { test } from 'node:test';

import { createWorkerHandler } from '../src/index.ts';
import { PREFERENCES_KEY } from '../src/schema.ts';
import type { Env, FetchImpl, Preferences, Session } from '../src/types.ts';

// Cloudflare adds this method to Web Crypto. Node supplies the same primitive
// through node:crypto, so tests exercise the production authentication path.
Object.defineProperty(crypto.subtle, 'timingSafeEqual', {
  value(left: ArrayBuffer, right: ArrayBuffer) {
    assert.equal(left.byteLength, 32);
    assert.equal(right.byteLength, 32);
    return timingSafeEqual(new Uint8Array(left), new Uint8Array(right));
  },
});

const SECRET = 'a'.repeat(32);
const SESSION_KEY = 'session:v1';
const NOW = 1764340000;
const ORIGIN = 'https://sync.example';
const CONTROLLER = { scheduledTime: NOW * 1000, cron: '0 */12 * * *' };
const SESSION: Session = {
  schemaVersion: 1,
  version: 1,
  updatedAt: NOW - 100,
  lastRefreshedAt: NOW - 100,
  lastRefreshStatus: 'ok',
  lastRefreshErrorCode: null,
  deviceProfile: { deviceUuid: 'shared-uuid', model: 'Test Phone', osVersion: '16' },
  token: {
    accessToken: 'old-access', refreshToken: 'old-refresh', userID: 'test-user',
    expires: NOW + 86400, expiresIn: 604800, scope: 'all', tokenType: 'Bearer',
  },
  v1Token: { accessToken: 'old-v1', refreshToken: '', expires: 0, tokenType: 'Bearer' },
  cookies: { 'api.5th.zone': { sid: 'old', remove: 'me' }, 'acs.vankeservice.com': { acs: 'cookie' } },
  mobile: '13800138000',
  nickname: '昵称',
};

const PREFERENCES: Preferences = {
  schemaVersion: 1,
  version: 1,
  updatedAt: NOW - 100,
  favoriteDevicesByProject: { 'PROJECT-1': ['easygo:NORTH'] },
  quickDeviceOrderByProject: { 'PROJECT-1': ['easygo:NORTH', 'easygo:SOUTH'] },
  doorLocations: {
    'easygo:NORTH': {
      deviceKey: 'easygo:NORTH',
      deviceName: '北门',
      latitude: 25,
      longitude: 121,
      accuracyMeters: 5,
      savedAt: '2026-11-29T00:00:00.000Z',
    },
  },
  disabledDoorLocationKeys: ['easygo:SOUTH'],
};

class MemoryKV {
  value: Session | null;
  preferences: Preferences | null;
  readonly operations: string[] = [];

  constructor(initial: Session | null, preferences: Preferences | null = null) {
    this.value = structuredClone(initial);
    this.preferences = structuredClone(preferences);
  }

  async get(key: string, type: 'json') {
    assert.equal(type, 'json');
    this.operations.push('get');
    if (key === SESSION_KEY) return structuredClone(this.value);
    assert.equal(key, PREFERENCES_KEY);
    return structuredClone(this.preferences);
  }

  async put(key: string, value: string) {
    this.operations.push('put');
    if (key === SESSION_KEY) {
      this.value = JSON.parse(value);
      return;
    }
    assert.equal(key, PREFERENCES_KEY);
    this.preferences = JSON.parse(value);
  }

  async delete(key: string) {
    this.operations.push('delete');
    if (key === SESSION_KEY) {
      this.value = null;
      return;
    }
    assert.equal(key, PREFERENCES_KEY);
    this.preferences = null;
  }
}

function fixture(
  initial: Session | null = null,
  fetchImpl?: FetchImpl,
  preferences: Preferences | null = null,
) {
  const kv = new MemoryKV(initial, preferences);
  const env: Env = { OPENZHER_KV: kv, SYNC_SECRET: SECRET };
  let nowSeconds = NOW;
  const worker = createWorkerHandler({
    now: () => nowSeconds * 1000,
    fetchImpl: fetchImpl ?? (() => { throw new Error('Unexpected upstream request'); }),
  });
  function request(path: string, { authorization = `Bearer ${SECRET}`, ...options }:
    RequestInit & { authorization?: string } = {}) {
    const headers = new Headers(options.headers);
    if (authorization) headers.set('Authorization', authorization);
    return new Request(new URL(path, ORIGIN), { ...options, headers });
  }
  async function send(path: string, options?: Parameters<typeof request>[1]) {
    const response = await worker.fetch(request(path, options), env);
    assertHygiene(response);
    return response;
  }
  return { kv, env, worker, request, send, advance: (seconds: number) => { nowSeconds += seconds; } };
}

function assertHygiene(response: Response) {
  assert.equal(response.headers.get('cache-control'), 'no-store, no-cache, must-revalidate');
  assert.equal(response.headers.get('pragma'), 'no-cache');
  assert.equal(response.headers.get('x-content-type-options'), 'nosniff');
  assert.equal(response.headers.get('referrer-policy'), 'no-referrer');
  assert.equal(response.headers.has('www-authenticate'), false);
  assert.equal([...response.headers.keys()].some((key) => key.startsWith('access-control-')), false);
}

function assertBare404(response: Response) {
  assertHygiene(response);
  assert.equal(response.status, 404);
  assert.equal(response.statusText, 'Not Found');
  assert.equal(response.body, null);
  assert.deepEqual([...response.headers.keys()].sort(), [
    'cache-control', 'pragma', 'referrer-policy', 'x-content-type-options',
  ]);
}

test('auth and protocol failures look identical across paths and methods, before KV or body access', async () => {
  const { kv, env, request, worker, send } = fixture(SESSION);
  for (const path of ['/v1/session', '/v1/session/refresh', '/v1/preferences', '/unexpected', '/']) {
    for (const method of ['GET', 'PUT', 'POST', 'DELETE', 'HEAD', 'OPTIONS', 'PATCH']) {
      for (const authorization of ['', 'Basic abc', 'Bearer wrong', `Bearer ${SECRET}, bogus`]) {
        const incoming = request(path, { method, authorization });
        Object.defineProperty(incoming, 'body', {
          get() { assert.fail('unauthenticated body inspected'); },
        });
        assertBare404(await worker.fetch(incoming, env));
      }
    }
  }
  assertBare404(await send(`/v1/session?secret=${SECRET}`, { authorization: '' }));
  assertBare404(await send('/v1/session', {
    authorization: '', method: 'PUT', body: JSON.stringify({ secret: SECRET }),
  }));
  assertBare404(await send('http://sync.example/v1/session'));
  assertBare404(await send('http://localhost.example/v1/session'));
  assertBare404(await send('http://[::1]/v1/session'));
  assertBare404(await send('http://localhost:8787/v1/preferences'));
  assert.deepEqual(kv.operations, []);

  assert.equal((await send('http://localhost:8787/v1/session')).status, 200);
  assert.equal((await send('http://127.0.0.1:8787/v1/session')).status, 200);
});

test('missing, empty and short trimmed deployment secrets fail closed', async () => {
  const { env, kv, send } = fixture(SESSION);
  for (const secret of [undefined, '', '     ', `  ${'x'.repeat(31)}  `]) {
    env.SYNC_SECRET = secret;
    assertBare404(await send('/v1/session'));
    assertBare404(await send('/v1/session/refresh', { method: 'POST' }));
  }
  assert.deepEqual(kv.operations, []);
  env.SYNC_SECRET = `  ${SECRET}  `;
  assert.equal((await send('/v1/session')).status, 200);
});

test('authenticated routing errors and sanitized internal errors carry security headers', async () => {
  const { send, env } = fixture();
  const notFound = await send('/other');
  assert.equal(notFound.status, 404);
  assert.deepEqual(await notFound.json(), { error: 'not_found' });
  for (const path of ['/v1/session', '/v1/session/refresh', '/v1/preferences']) {
    const unsupported = await send(path, { method: 'OPTIONS' });
    assert.equal(unsupported.status, 405);
    assert.deepEqual(await unsupported.json(), { error: 'method_not_allowed' });
  }
  env.OPENZHER_KV.get = async () => { throw new Error('sensitive storage detail'); };
  const failed = await send('/v1/session');
  assert.equal(failed.status, 500);
  assert.deepEqual(await failed.json(), { error: 'internal_error' });
});

test('GET, PUT, conditional GET and DELETE use one allowlisted session', async () => {
  const { kv, send } = fixture();
  const empty = await send('/v1/session');
  assert.equal(empty.status, 200);
  assert.deepEqual(await empty.json(), { hasSession: false });
  assert.equal(empty.headers.has('etag'), false);

  const saved = await send('/v1/session?key=other', {
    method: 'PUT',
    body: JSON.stringify({
      ...SESSION,
      schemaVersion: 99,
      version: 42,
      expectedVersion: 0,
      extra: SECRET,
      deviceProfile: { ...SESSION.deviceProfile, extra: true },
      token: { ...SESSION.token, extra: true },
      v1Token: { ...SESSION.v1Token, extra: true },
      cookies: {
        'api.5th.zone': { ...SESSION.cookies['api.5th.zone'], wrong: 42 },
        'acs.vankeservice.com': SESSION.cookies['acs.vankeservice.com'],
        'untrusted.example': { leak: SECRET },
      },
    }),
  });
  const expected = { ...SESSION, updatedAt: NOW, lastRefreshedAt: NOW };
  assert.equal(saved.status, 200);
  assert.equal(saved.headers.get('etag'), '"1"');
  assert.deepEqual(await saved.json(), { hasSession: true, session: expected });
  assert.deepEqual(kv.value, expected);

  for (const tag of ['"1"', '1', 'W/"1"', '"0", W/"1"']) {
    const response = await send('/v1/session', { headers: { 'If-None-Match': tag } });
    assert.equal(response.status, 304);
    assert.equal(response.body, null);
    assert.equal(response.headers.get('etag'), '"1"');
  }
  const found = await send('/v1/session', { headers: { 'If-None-Match': '"0"' } });
  assert.equal(found.status, 200);
  assert.deepEqual(await found.json(), { hasSession: true, session: expected });

  const next = await send('/v1/session', {
    method: 'PUT',
    body: JSON.stringify({ token: SESSION.token, deviceProfile: SESSION.deviceProfile, expectedVersion: 1 }),
  });
  assert.equal(next.headers.get('etag'), '"2"');
  assert.deepEqual(kv.value, { ...expected, version: 2, v1Token: null, cookies: {}, mobile: '', nickname: '' });

  const deleted = await send('/v1/session', { method: 'DELETE' });
  assert.equal(deleted.status, 204);
  assert.equal(deleted.body, null);
  assert.equal(kv.value, null);
  assert.deepEqual(await (await send('/v1/session')).json(), { hasSession: false });
});

test('GET, PUT, conditional GET and DELETE use an independent allowlisted preferences key', async () => {
  const { kv, send } = fixture();
  const empty = await send('/v1/preferences');
  assert.equal(empty.status, 200);
  assert.deepEqual(await empty.json(), { hasPreferences: false });
  assert.equal(empty.headers.has('etag'), false);

  const saved = await send('/v1/preferences', {
    method: 'PUT',
    body: JSON.stringify({
      ...PREFERENCES,
      schemaVersion: 99,
      version: 42,
      updatedAt: 42,
      expectedVersion: 0,
      extra: SECRET,
      favoriteDevicesByProject: {
        ' PROJECT-1 ': ['easygo:NORTH', 'easygo:NORTH'],
      },
      quickDeviceOrderByProject: PREFERENCES.quickDeviceOrderByProject,
      doorLocations: PREFERENCES.doorLocations,
      disabledDoorLocationKeys: ['easygo:SOUTH', 'easygo:SOUTH'],
    }),
  });
  assert.equal(saved.status, 200);
  assert.equal(saved.headers.get('etag'), '"1"');
  const expected: Preferences = {
    ...PREFERENCES,
    updatedAt: NOW,
    favoriteDevicesByProject: { 'PROJECT-1': ['easygo:NORTH'] },
  };
  assert.deepEqual(await saved.json(), { hasPreferences: true, preferences: expected });
  assert.deepEqual(kv.preferences, expected);
  assert.equal(kv.value, null);

  for (const tag of ['"1"', '1', 'W/"1"', '"0", W/"1"']) {
    const response = await send('/v1/preferences', { headers: { 'If-None-Match': tag } });
    assert.equal(response.status, 304);
    assert.equal(response.body, null);
    assert.equal(response.headers.get('etag'), '"1"');
  }
  const found = await send('/v1/preferences', { headers: { 'If-None-Match': '"0"' } });
  assert.equal(found.status, 200);
  assert.deepEqual(await found.json(), { hasPreferences: true, preferences: expected });

  const conflict = await send('/v1/preferences', {
    method: 'PUT',
    body: JSON.stringify({ ...expected, expectedVersion: 0 }),
  });
  assert.equal(conflict.status, 409);
  assert.deepEqual(await conflict.json(), { error: 'version_conflict', version: 1 });

  const deleted = await send('/v1/preferences', { method: 'DELETE' });
  assert.equal(deleted.status, 204);
  assert.equal(deleted.body, null);
  assert.equal(kv.preferences, null);
});

test('preferences PUT rejects invalid payloads and bodies over the byte limit', async () => {
  const { kv, send } = fixture();
  for (const body of [
    '{',
    JSON.stringify({ ...PREFERENCES, favoriteDevicesByProject: [] }),
    JSON.stringify({ ...PREFERENCES, doorLocations: { bad: { ...PREFERENCES.doorLocations['easygo:NORTH'], latitude: 91 } } }),
    JSON.stringify({ ...PREFERENCES, disabledDoorLocationKeys: [' '] }),
    JSON.stringify({ ...PREFERENCES, expectedVersion: -1 }),
  ]) {
    const response = await send('/v1/preferences', { method: 'PUT', body });
    assert.equal(response.status, 400);
    assert.deepEqual(await response.json(), { error: 'invalid_payload' });
  }
  for (const options of [
    { headers: { 'Content-Length': '32769' }, body: '{}' },
    { body: JSON.stringify({ ...PREFERENCES, doorLocations: {}, disabledDoorLocationKeys: ['你'.repeat(17000)] }) },
  ]) {
    const response = await send('/v1/preferences', { method: 'PUT', ...options });
    assert.equal(response.status, 413);
    assert.deepEqual(await response.json(), { error: 'payload_too_large' });
  }
  assert.equal(kv.preferences, null);
});

test('DELETE session purges both session and preferences', async () => {
  const { kv, send } = fixture(SESSION, undefined, PREFERENCES);
  const deleted = await send('/v1/session', { method: 'DELETE' });
  assert.equal(deleted.status, 204);
  assert.equal(kv.value, null);
  assert.equal(kv.preferences, null);
});

test('PUT rejects oversize bodies by declared and actual UTF-8 byte length and accepts the exact limit', async () => {
  const { kv, send } = fixture();
  const options = [
    { headers: { 'Content-Length': '32769' }, body: '{}' },
    { body: JSON.stringify({ ...SESSION, nickname: '你'.repeat(11000) }) },
  ];
  for (const option of options) {
    const result = await send('/v1/session', { method: 'PUT', ...option });
    assert.equal(result.status, 413);
    assert.deepEqual(await result.json(), { error: 'payload_too_large' });
  }
  assert.deepEqual(kv.operations, []);
  const json = JSON.stringify(SESSION);
  const exact = json + ' '.repeat(32768 - Buffer.byteLength(json));
  assert.equal((await send('/v1/session', { method: 'PUT', body: exact })).status, 200);
});

test('PUT rejects malformed payloads and reports optimistic version conflicts', async () => {
  const { kv, send } = fixture(SESSION);
  for (const body of [
    '{', 'null', '[]', new Uint8Array([255]),
    JSON.stringify({ ...SESSION, deviceProfile: { ...SESSION.deviceProfile, deviceUuid: '' } }),
    JSON.stringify({ ...SESSION, deviceProfile: { ...SESSION.deviceProfile, deviceUuid: 'x'.repeat(65) } }),
    JSON.stringify({ ...SESSION, deviceProfile: { ...SESSION.deviceProfile, model: 1 } }),
    JSON.stringify({ ...SESSION, token: { ...SESSION.token, expires: '5' } }),
    JSON.stringify({ ...SESSION, token: { ...SESSION.token, expires: 0 } }),
    JSON.stringify({ ...SESSION, token: { ...SESSION.token, userID: ' ' } }),
    JSON.stringify({ ...SESSION, token: { ...SESSION.token, refreshToken: '' } }),
    JSON.stringify({ ...SESSION, token: { ...SESSION.token, accessToken: '' } }),
    JSON.stringify({ ...SESSION, expectedVersion: 1.5 }),
    JSON.stringify({ ...SESSION, v1Token: [] }),
    JSON.stringify({ ...SESSION, cookies: [] }),
    JSON.stringify({ ...SESSION, nickname: 1 }),
  ]) {
    const result = await send('/v1/session', { method: 'PUT', body });
    assert.equal(result.status, 400);
    assert.deepEqual(await result.json(), { error: 'invalid_payload' });
  }
  assert.deepEqual(kv.operations, []);

  const conflict = await send('/v1/session', {
    method: 'PUT',
    body: JSON.stringify({ ...SESSION, expectedVersion: 0 }),
  });
  assert.equal(conflict.status, 409);
  assert.deepEqual(await conflict.json(), { error: 'version_conflict', version: 1 });
  assert.deepEqual(kv.value, SESSION);
});

test('refresh sends the shared device and cookies, persists rotated credentials and deduplicates for 60s', async () => {
  const requests: { url: string; options?: RequestInit }[] = [];
  const { send, kv, advance } = fixture(SESSION, async (url, options) => {
    requests.push({ url, options });
    if (url.endsWith('/p/v1token')) {
      return Response.json({ code: 0, data: { accessToken: 'new-v1' } },
        { headers: { 'Set-Cookie': 'v1=legacy; Path=/' } });
    }
    const headers = new Headers();
    headers.append('Set-Cookie', 'sid=rotated; Expires=Wed, 21 Oct 2037 07:28:00 GMT');
    headers.append('Set-Cookie', 'remove=value; Max-Age=0');
    headers.append('Set-Cookie', 'extra=value==; Path=/');
    return Response.json({
      code: 200, result: { ...SESSION.token, accessToken: 'new-access', refreshToken: 'new-refresh' },
    }, { headers });
  });
  const refreshed = await send('/v1/session/refresh', { method: 'POST' });
  assert.equal(refreshed.status, 200);
  assert.equal(refreshed.headers.get('etag'), '"2"');
  assert.deepEqual(await refreshed.json(), { hasSession: true, refreshed: true, session: kv.value });
  assert.equal(kv.value?.lastRefreshStatus, 'ok');
  assert.equal(kv.value?.lastRefreshErrorCode, null);
  assert.equal(kv.value?.updatedAt, NOW);
  assert.equal(kv.value?.lastRefreshedAt, NOW);
  assert.equal(kv.value?.token.refreshToken, 'new-refresh');
  assert.equal(kv.value?.v1Token?.accessToken, 'new-v1');
  assert.deepEqual(kv.value?.cookies, {
    'api.5th.zone': { sid: 'rotated', extra: 'value==', v1: 'legacy' },
    'acs.vankeservice.com': { acs: 'cookie' },
  });

  assert.equal(requests.length, 2);
  const [primary, v1] = requests;
  assert.equal(primary.url, 'https://api.5th.zone/auth/v3/external/oauth/accessToken');
  assert.equal(primary.options?.method, 'POST');
  assert.equal(primary.options?.redirect, 'error');
  assert.deepEqual(JSON.parse(primary.options?.body as string), {
    clientKey: 'd0f42e4t0x3z3ung70flqcp1lf3h8nox',
    clientSecret: 'i3uu1u16d46m4e9txingtsncme8fm5gt',
    grantType: 'refresh_token',
    refreshToken: SESSION.token.refreshToken,
  });
  const headers = new Headers(primary.options?.headers);
  for (const [key, value] of Object.entries({
    'X-Platform': 'Android', 'X-Version': '6.0.22', 'X-API-Version': '20260130',
    'X-Device-ID': 'shared-uuid', 'X-Timestamp': String(NOW * 1000),
    'User-Agent': 'Zhuzher-Android-6.0.22-Test Phone-16',
    'Zhuzher-Project-Code': '', 'Content-Type': 'application/json; charset=UTF-8',
    Cookie: 'sid=old; remove=me',
  })) assert.equal(headers.get(key), value);
  assert.equal(headers.has('Authorization'), false);
  assert.equal(v1.url, 'https://api.5th.zone/p/v1token');
  assert.equal(v1.options?.method, 'GET');
  assert.equal(new Headers(v1.options?.headers).get('Authorization'), 'Bearer new-access');
  assert.equal(new Headers(v1.options?.headers).get('Cookie'), 'sid=rotated; extra=value==');

  advance(59);
  const cooldown = await send('/v1/session/refresh', { method: 'POST' });
  assert.equal(cooldown.headers.get('etag'), '"2"');
  assert.deepEqual(await cooldown.json(), { hasSession: true, refreshed: false, session: kv.value });
  assert.equal(requests.length, 2);
  advance(1);
  assert.equal((await send('/v1/session/refresh', { method: 'POST' })).headers.get('etag'), '"3"');
  assert.equal(requests.length, 4);
});

test('a token expiring within 300s bypasses cooldown and a v1 failure preserves its old token', async () => {
  const { send, kv } = fixture({
    ...SESSION, lastRefreshedAt: NOW - 1, token: { ...SESSION.token, expires: NOW + 300 },
  }, async (url) => url.endsWith('/p/v1token')
    ? new Response('sensitive payload', { status: 500 })
    : Response.json({ code: '0', data: { accessToken: 'rotated', expiresIn: '604800' } }));
  assert.equal((await send('/v1/session/refresh', { method: 'POST' })).status, 200);
  assert.equal(kv.value?.token.expires, NOW + 604800);
  assert.equal(kv.value?.token.refreshToken, SESSION.token.refreshToken);
  assert.deepEqual(kv.value?.v1Token, SESSION.v1Token);
});

test('refresh failures only update status and a sanitized code', async () => {
  const failures: [FetchImpl, number][] = [
    [async () => new Response('sensitive payload', { status: 401 }), 401],
    [async () => Response.json({ code: 999001, message: SECRET }), 999001],
    [async () => Response.json({ code: SECRET, result: SESSION }), -1],
    [async () => Response.json({ code: 0, result: { accessToken: '' } }), -1],
    [async () => new Response('not json'), -1],
    [async () => { throw new Error(SECRET); }, -1],
  ];
  for (const [upstream, code] of failures) {
    const { send, kv } = fixture(SESSION, upstream);
    const failure = await send('/v1/session/refresh', { method: 'POST' });
    assert.equal(failure.status, 502);
    assert.deepEqual(await failure.json(), { error: 'upstream_refresh_failed', code });
    assert.deepEqual(kv.value, { ...SESSION, lastRefreshStatus: 'failed', lastRefreshErrorCode: code });
  }
});

test('refresh handles empty sessions, missing refresh tokens and in-flight deletion', async () => {
  const { send, kv } = fixture();
  const empty = await send('/v1/session/refresh', { method: 'POST' });
  assert.equal(empty.status, 404);
  assert.deepEqual(await empty.json(), { error: 'no_session' });
  kv.value = { ...SESSION, token: { ...SESSION.token, refreshToken: '' } };
  const missing = await send('/v1/session/refresh', { method: 'POST' });
  assert.equal(missing.status, 400);
  assert.deepEqual(await missing.json(), { error: 'missing_refresh_token' });

  const concurrent = fixture(SESSION, async () => {
    await concurrent.send('/v1/session', { method: 'DELETE' });
    return Response.json({ code: 200, result: { accessToken: 'new' } });
  });
  const response = await concurrent.send('/v1/session/refresh', { method: 'POST' });
  assert.equal(response.status, 404);
  assert.equal(concurrent.kv.value, null);
});

test('Cron ignores absent/missing/fresh sessions and refreshes below the three-day threshold', async () => {
  const sessions: (Session | null)[] = [
    null,
    { ...SESSION, token: { ...SESSION.token, refreshToken: '' } },
    { ...SESSION, token: { ...SESSION.token, expires: NOW + 259200 } },
    { ...SESSION, token: { ...SESSION.token, expires: NOW + 259199 } },
  ];
  for (const [index, session] of sessions.entries()) {
    let upstreamCalls = 0;
    const { env, kv, worker } = fixture(session, async () => {
      upstreamCalls += 1;
      return Response.json({ code: 0, result: { accessToken: 'cron-access', expiresIn: 604800 } });
    });
    await worker.scheduled(CONTROLLER, env);
    assert.equal(upstreamCalls, index === 3 ? 2 : 0);
    assert.equal(kv.value?.token.accessToken, index === 3 ? 'cron-access' : session?.token.accessToken);
    assert.equal(kv.value?.version, index === 3 ? 2 : session?.version);
  }
});

test('Cron records refresh failures and logs only an event and sanitized code', async (t) => {
  const log = t.mock.method(console, 'error', () => {});
  const { worker, env, kv } = fixture(SESSION, async () =>
    Response.json({ code: 700, message: SECRET, result: SESSION }));
  await worker.scheduled(CONTROLLER, env);
  assert.deepEqual(kv.value, { ...SESSION, lastRefreshStatus: 'failed', lastRefreshErrorCode: 700 });
  assert.deepEqual(log.mock.calls.map((call) => call.arguments), [['scheduled_refresh_failed', 700]]);
});

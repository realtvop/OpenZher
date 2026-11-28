import type { Cookies, DeviceProfile, Session, SessionData, Token, V1Token } from './types.ts';

export const SESSION_KEY = 'session:v1';
export const MAX_BODY_BYTES = 32768;

export function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function isNonEmpty(value: unknown): value is string {
  return typeof value === 'string' && value.trim().length > 0;
}

function isInteger(value: unknown): value is number {
  return typeof value === 'number' && Number.isSafeInteger(value);
}

function readDeviceProfile(value: unknown): DeviceProfile | null {
  if (!isObject(value)) return null;
  const { deviceUuid, model, osVersion } = value;
  if (!isNonEmpty(deviceUuid) || deviceUuid.length > 64 ||
      typeof model !== 'string' || typeof osVersion !== 'string') return null;
  return { deviceUuid, model, osVersion };
}

export function readToken(value: unknown, allowMissingRefreshToken = false): Token | null {
  if (!isObject(value)) return null;
  const { accessToken, refreshToken = '', expires, userID, expiresIn = 604800,
    scope = 'all', tokenType = 'Bearer' } = value;
  if (!isNonEmpty(accessToken) || !isNonEmpty(userID) ||
      !(isNonEmpty(refreshToken) || (allowMissingRefreshToken && refreshToken === '')) ||
      !isInteger(expires) || expires <= 0 || !isInteger(expiresIn) || expiresIn < 0 ||
      typeof scope !== 'string' || typeof tokenType !== 'string') return null;
  return { accessToken, refreshToken, expires, expiresIn, userID, scope, tokenType };
}

export function readV1Token(value: unknown): V1Token | null {
  if (!isObject(value)) return null;
  const { accessToken, refreshToken = '', expires = 0, tokenType = 'Bearer' } = value;
  if (!isNonEmpty(accessToken) || typeof refreshToken !== 'string' ||
      !isInteger(expires) || expires < 0 || typeof tokenType !== 'string') return null;
  return { accessToken, refreshToken, expires, tokenType };
}

function readCookies(value: Record<string, unknown>): Cookies {
  const cookies: Cookies = {};
  for (const host of ['api.5th.zone', 'acs.vankeservice.com'] as const) {
    const entries = value[host];
    if (!isObject(entries)) continue;
    cookies[host] = Object.fromEntries(
      Object.entries(entries).filter((entry): entry is [string, string] => typeof entry[1] === 'string'),
    );
  }
  return cookies;
}

function readSessionData(value: Record<string, unknown>, allowMissingRefreshToken = false): SessionData | null {
  const deviceProfile = readDeviceProfile(value.deviceProfile);
  const token = readToken(value.token, allowMissingRefreshToken);
  const v1Token = readV1Token(value.v1Token);
  const { cookies = {}, mobile = '', nickname = '' } = value;
  if (!deviceProfile || !token || (value.v1Token != null && !v1Token) ||
      !isObject(cookies) || typeof mobile !== 'string' || typeof nickname !== 'string') return null;
  return { deviceProfile, token, v1Token, cookies: readCookies(cookies), mobile, nickname };
}

export function readPutPayload(value: unknown): { data: SessionData; expectedVersion?: number } | null {
  if (!isObject(value)) return null;
  const { expectedVersion } = value;
  if (expectedVersion !== undefined && !isInteger(expectedVersion)) return null;
  const data = readSessionData(value);
  return data ? { data, expectedVersion } : null;
}

export function readStoredSession(value: unknown): Session | null {
  if (value === null) return null;
  if (isObject(value)) {
    const { schemaVersion, version, updatedAt, lastRefreshedAt, lastRefreshStatus, lastRefreshErrorCode } = value;
    // Older or externally populated KV may be missing a refresh token.
    const data = readSessionData(value, true);
    if (data && schemaVersion === 1 && isInteger(version) && version >= 1 &&
        isInteger(updatedAt) && isInteger(lastRefreshedAt) &&
        (lastRefreshStatus === 'never' || lastRefreshStatus === 'ok' || lastRefreshStatus === 'failed') &&
        (lastRefreshErrorCode === null || isInteger(lastRefreshErrorCode))) {
      return { ...data, schemaVersion, version, updatedAt, lastRefreshedAt, lastRefreshStatus, lastRefreshErrorCode };
    }
  }
  throw new Error('invalid_stored_session');
}

export async function readRequestBody(request: Request): Promise<Uint8Array | null> {
  if (Number(request.headers.get('Content-Length')) > MAX_BODY_BYTES) return null;

  const bytes = new Uint8Array(MAX_BODY_BYTES);
  const reader = request.body?.getReader();
  if (!reader) return bytes.subarray(0, 0);

  let length = 0;
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) return bytes.subarray(0, length);
      if (length + value.byteLength > MAX_BODY_BYTES) {
        await reader.cancel().catch(() => {});
        return null;
      }
      bytes.set(value, length);
      length += value.byteLength;
    }
  } finally {
    reader.releaseLock();
  }
}

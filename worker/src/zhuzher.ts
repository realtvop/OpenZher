import { isObject, readToken, readV1Token } from './schema.ts';
import type { FetchImpl, Session, SessionData } from './types.ts';

const BASE_URL = 'https://api.5th.zone';
const API_HOST = 'api.5th.zone';
const COOKIE_NAME = /^[!#$%&'*+.^_`|~0-9A-Za-z-]+$/;
const COOKIE_VALUE = /^[\x21\x23-\x2B\x2D-\x3A\x3C-\x5B\x5D-\x7E]*$/;

export type RefreshResult =
  | { ok: true; data: Pick<SessionData, 'token' | 'v1Token' | 'cookies'> }
  | { ok: false; code: number };

function asInteger(value: unknown): unknown {
  if (typeof value === 'string' && /^-?\d+$/.test(value)) return Number(value);
  return value;
}

async function readResult(response: Response): Promise<
  { ok: true; data: Record<string, unknown> } | { ok: false; code: number }
> {
  if (!response.ok) return { ok: false, code: response.status };
  const body: unknown = await response.json();
  if (!isObject(body)) return { ok: false, code: -1 };
  const code = asInteger(body.code);
  if (code !== 200 && code !== 0) {
    return { ok: false, code: typeof code === 'number' && Number.isSafeInteger(code) ? code : -1 };
  }
  const data = body.result ?? body.data;
  return isObject(data) ? { ok: true, data } : { ok: false, code: -1 };
}

type CookieHeaders = Headers & {
  getSetCookie?(): string[];
  getAll?(name: 'Set-Cookie'): string[];
};

function updateCookies(jar: Record<string, string>, response: Response, nowMs: number): void {
  const headers: CookieHeaders = response.headers;
  const lines = headers.getSetCookie?.() ?? headers.getAll?.('Set-Cookie') ??
    headers.get('Set-Cookie')?.split(/,(?=\s*[^=;,\s]+\s*=)/) ?? [];
  for (const line of lines) {
    const [pair, ...attributes] = line.split(';');
    const equals = pair.indexOf('=');
    if (equals < 1) continue;
    const name = pair.slice(0, equals).trim();
    const value = pair.slice(equals + 1).trim();
    if (!COOKIE_NAME.test(name) || !COOKIE_VALUE.test(value)) continue;
    const maxAge = attributes.find((attribute) => /^\s*max-age=/i.test(attribute));
    const expires = attributes.find((attribute) => /^\s*expires=/i.test(attribute));
    const age = maxAge === undefined ? NaN : Number(maxAge.split('=')[1]);
    const expired = Number.isFinite(age) ? age <= 0 :
      expires !== undefined && Date.parse(expires.split('=')[1]) <= nowMs;
    if (!value || expired) delete jar[name];
    else jar[name] = value;
  }
}

function buildHeaders(session: Session, nowMs: number, jar: Record<string, string>): Headers {
  const { deviceUuid, model, osVersion } = session.deviceProfile;
  const headers = new Headers({
    'X-Platform': 'Android',
    'X-Version': '6.0.22',
    'X-API-Version': '20260130',
    'X-Device-ID': deviceUuid,
    'X-Timestamp': String(nowMs),
    'User-Agent': `Zhuzher-Android-6.0.22-${model}-${osVersion}`,
    'Zhuzher-Project-Code': '',
  });
  const cookies = Object.entries(jar)
    .filter(([name, value]) => COOKIE_NAME.test(name) && COOKIE_VALUE.test(value))
    .map(([name, value]) => `${name}=${value}`);
  if (cookies.length > 0) headers.set('Cookie', cookies.join('; '));
  return headers;
}

export async function refreshZhuzherSession(
  session: Session, fetchImpl: FetchImpl, nowMs: number,
): Promise<RefreshResult> {
  const jar: Record<string, string> = Object.assign(Object.create(null), session.cookies[API_HOST]);
  try {
    const headers = buildHeaders(session, nowMs, jar);
    headers.set('Content-Type', 'application/json; charset=UTF-8');
    const response = await fetchImpl(`${BASE_URL}/auth/v3/external/oauth/accessToken`, {
      method: 'POST',
      headers,
      redirect: 'error',
      signal: AbortSignal.timeout(5000),
      body: JSON.stringify({
        clientKey: 'd0f42e4t0x3z3ung70flqcp1lf3h8nox',
        clientSecret: 'i3uu1u16d46m4e9txingtsncme8fm5gt',
        grantType: 'refresh_token',
        refreshToken: session.token.refreshToken,
      }),
    });
    const result = await readResult(response);
    if (!result.ok) return result;

    const data = result.data;
    const expiresIn = asInteger(data.expiresIn ?? session.token.expiresIn);
    const expires = asInteger(data.expires ?? (data.expiresIn != null &&
      typeof expiresIn === 'number' && expiresIn > 0
      ? Math.floor(nowMs / 1000) + expiresIn : session.token.expires));
    const token = readToken({
      accessToken: data.accessToken,
      refreshToken: data.refreshToken ?? session.token.refreshToken,
      userID: data.userID ?? data.userId ?? session.token.userID,
      expires,
      expiresIn,
      scope: data.scope ?? session.token.scope,
      tokenType: data.tokenType ?? session.token.tokenType,
    });
    if (!token) return { ok: false, code: -1 };
    updateCookies(jar, response, nowMs);

    let v1Token = session.v1Token;
    try {
      const v1Headers = buildHeaders(session, nowMs, jar);
      v1Headers.set('Authorization', `Bearer ${token.accessToken}`);
      const v1Response = await fetchImpl(`${BASE_URL}/p/v1token`, {
        method: 'GET',
        headers: v1Headers,
        redirect: 'error',
        signal: AbortSignal.timeout(5000),
      });
      const v1Result = await readResult(v1Response);
      if (v1Result.ok) {
        v1Token = readV1Token({
          ...v1Result.data,
          expires: asInteger(v1Result.data.expires),
        }) ?? v1Token;
        updateCookies(jar, v1Response, nowMs);
      }
    } catch {
      // Legacy v1 refresh is best effort.
    }

    const cookies = { ...session.cookies };
    if (Object.keys(jar).length > 0 || cookies[API_HOST]) cookies[API_HOST] = jar;
    return { ok: true, data: { token, v1Token, cookies } };
  } catch {
    return { ok: false, code: -1 };
  }
}

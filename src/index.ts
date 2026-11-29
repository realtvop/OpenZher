import {
  PREFERENCES_KEY,
  readPreferencesPutPayload,
  readPutPayload,
  readRequestBody,
  readStoredPreferences,
  readStoredSession,
  SESSION_KEY,
} from './schema.ts';
import { isAuthorized, respond } from './security.ts';
import type {
  Env,
  ExecutionContext,
  FetchImpl,
  Preferences,
  ScheduledController,
  Session,
} from './types.ts';
import { refreshZhuzherSession } from './zhuzher.ts';

const REFRESH_WINDOW_SECONDS = 259200;
const decoder = new TextDecoder('utf-8', { fatal: true });

type RefreshOutcome =
  | { session: Session; refreshed: boolean }
  | { code: number }
  | null;

function matchesVersion(header: string | null, version: number): boolean {
  const quoted = `"${version}"`;
  return header?.split(',').some((part) => {
    const tag = part.trim();
    return tag === quoted || tag === String(version) || tag === `W/${quoted}`;
  }) ?? false;
}

function readSession(env: Env): Promise<Session | null> {
  return env.OPENZHER_KV.get(SESSION_KEY, 'json').then(readStoredSession);
}

function writeSession(env: Env, session: Session): Promise<void> {
  return env.OPENZHER_KV.put(SESSION_KEY, JSON.stringify(session));
}

function readPreferences(env: Env): Promise<Preferences | null> {
  return env.OPENZHER_KV.get(PREFERENCES_KEY, 'json').then(readStoredPreferences);
}

function writePreferences(env: Env, preferences: Preferences): Promise<void> {
  return env.OPENZHER_KV.put(PREFERENCES_KEY, JSON.stringify(preferences));
}

export function createWorkerHandler({
  fetchImpl = (input, init) => fetch(input, init),
  now = Date.now,
}: { fetchImpl?: FetchImpl; now?: () => number } = {}) {
  async function refresh(env: Env, session: Session, nowMs: number): Promise<RefreshOutcome> {
    const result = await refreshZhuzherSession(session, fetchImpl, nowMs);

    // Check for changes visible in KV while the upstream request was in flight.
    const current = await readSession(env);
    if (!current) return null;
    if (current.version !== session.version || current.updatedAt !== session.updatedAt ||
        current.token.refreshToken !== session.token.refreshToken ||
        current.token.accessToken !== session.token.accessToken) {
      return { session: current, refreshed: false };
    }

    if (!result.ok) {
      await writeSession(env, {
        ...current,
        lastRefreshStatus: 'failed',
        lastRefreshErrorCode: result.code,
      });
      return { code: result.code };
    }

    const nowSec = Math.floor(nowMs / 1000);
    const saved: Session = {
      ...current,
      ...result.data,
      version: current.version + 1,
      updatedAt: nowSec,
      lastRefreshedAt: nowSec,
      lastRefreshStatus: 'ok',
      lastRefreshErrorCode: null,
    };
    await writeSession(env, saved);
    return { session: saved, refreshed: true };
  }

  return {
    async fetch(request: Request, env: Env, _ctx?: ExecutionContext): Promise<Response> {
      const requestUrl = new URL(request.url);
      if (requestUrl.pathname === '/v1/preferences' && requestUrl.protocol !== 'https:') {
        return respond(404);
      }
      try {
        if (!await isAuthorized(request, env.SYNC_SECRET)) return respond(404);
      } catch {
        return respond(404);
      }

      try {
        const { pathname } = new URL(request.url);
        if (pathname === '/v1/session/refresh') {
          if (request.method !== 'POST') return respond(405, { error: 'method_not_allowed' });
          const session = await readSession(env);
          if (!session) return respond(404, { error: 'no_session' });
          if (!session.token.refreshToken) return respond(400, { error: 'missing_refresh_token' });
          const nowMs = now();
          const nowSec = Math.floor(nowMs / 1000);
          if (session.lastRefreshStatus === 'ok' && nowSec - session.lastRefreshedAt < 60 &&
              session.token.expires > nowSec + 300) {
            return respond(200, { hasSession: true, refreshed: false, session }, session.version);
          }
          const result = await refresh(env, session, nowMs);
          if (!result) return respond(404, { error: 'no_session' });
          if ('code' in result) {
            return respond(502, { error: 'upstream_refresh_failed', code: result.code });
          }
          return respond(200, { hasSession: true, ...result }, result.session.version);
        }

        if (pathname === '/v1/preferences') {
          switch (request.method) {
            case 'GET': {
              const preferences = await readPreferences(env);
              if (!preferences) return respond(200, { hasPreferences: false });
              if (matchesVersion(request.headers.get('If-None-Match'), preferences.version)) {
                return respond(304, null, preferences.version);
              }
              return respond(200, { hasPreferences: true, preferences }, preferences.version);
            }
            case 'PUT': {
              let payload: ReturnType<typeof readPreferencesPutPayload>;
              try {
                const bytes = await readRequestBody(request);
                if (bytes === null) return respond(413, { error: 'payload_too_large' });
                payload = readPreferencesPutPayload(JSON.parse(decoder.decode(bytes)));
              } catch {
                return respond(400, { error: 'invalid_payload' });
              }
              if (!payload) return respond(400, { error: 'invalid_payload' });

              const existing = await readPreferences(env);
              const version = existing?.version ?? 0;
              if (payload.expectedVersion !== undefined && payload.expectedVersion !== version) {
                return respond(409, { error: 'version_conflict', version });
              }
              const preferences: Preferences = {
                ...payload.data,
                schemaVersion: 1,
                version: version + 1,
                updatedAt: Math.floor(now() / 1000),
              };
              await writePreferences(env, preferences);
              return respond(200, { hasPreferences: true, preferences }, preferences.version);
            }
            case 'DELETE':
              await env.OPENZHER_KV.delete(PREFERENCES_KEY);
              return respond(204);
            default:
              return respond(405, { error: 'method_not_allowed' });
          }
        }

        if (pathname !== '/v1/session') return respond(404, { error: 'not_found' });

        switch (request.method) {
          case 'GET': {
            const session = await readSession(env);
            if (!session) return respond(200, { hasSession: false });
            if (matchesVersion(request.headers.get('If-None-Match'), session.version)) {
              return respond(304, null, session.version);
            }
            return respond(200, { hasSession: true, session }, session.version);
          }
          case 'PUT': {
            let payload: ReturnType<typeof readPutPayload>;
            try {
              const bytes = await readRequestBody(request);
              if (bytes === null) return respond(413, { error: 'payload_too_large' });
              payload = readPutPayload(JSON.parse(decoder.decode(bytes)));
            } catch {
              return respond(400, { error: 'invalid_payload' });
            }
            if (!payload) return respond(400, { error: 'invalid_payload' });

            const existing = await readSession(env);
            const version = existing?.version ?? 0;
            if (payload.expectedVersion !== undefined && payload.expectedVersion !== version) {
              return respond(409, { error: 'version_conflict', version });
            }
            const nowSec = Math.floor(now() / 1000);
            const session: Session = {
              ...payload.data,
              schemaVersion: 1,
              version: version + 1,
              updatedAt: nowSec,
              lastRefreshedAt: nowSec,
              lastRefreshStatus: 'ok',
              lastRefreshErrorCode: null,
            };
            await writeSession(env, session);
            return respond(200, { hasSession: true, session }, session.version);
          }
          case 'DELETE':
            await Promise.all([
              env.OPENZHER_KV.delete(SESSION_KEY),
              env.OPENZHER_KV.delete(PREFERENCES_KEY),
            ]);
            return respond(204);
          default:
            return respond(405, { error: 'method_not_allowed' });
        }
      } catch {
        return respond(500, { error: 'internal_error' });
      }
    },

    async scheduled(_controller: ScheduledController, env: Env, _ctx?: ExecutionContext): Promise<void> {
      try {
        const session = await readSession(env);
        if (!session?.token.refreshToken) return;
        const nowMs = now();
        if (session.token.expires - Math.floor(nowMs / 1000) >= REFRESH_WINDOW_SECONDS) return;
        const result = await refresh(env, session, nowMs);
        if (result && 'code' in result) console.error('scheduled_refresh_failed', result.code);
      } catch {
        console.error('scheduled_refresh_error');
        throw new Error('scheduled_refresh_error');
      }
    },
  };
}

export default createWorkerHandler();

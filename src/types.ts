export interface KVNamespace {
  get(key: string, type: 'json'): Promise<unknown>;
  put(key: string, value: string): Promise<void>;
  delete(key: string): Promise<void>;
}

export interface ScheduledController {
  readonly scheduledTime: number;
  readonly cron: string;
}

export interface ExecutionContext {
  waitUntil(promise: Promise<unknown>): void;
}

export interface Env {
  OPENZHER_KV: KVNamespace;
  SYNC_SECRET?: string;
}

export type FetchImpl = (input: string, init?: RequestInit) => Promise<Response>;

export type DeviceProfile = {
  deviceUuid: string;
  model: string;
  osVersion: string;
};

export type V1Token = {
  accessToken: string;
  refreshToken: string;
  expires: number;
  tokenType: string;
};

export type Token = V1Token & {
  expiresIn: number;
  userID: string;
  scope: string;
};

export type Cookies = Partial<Record<'api.5th.zone' | 'acs.vankeservice.com', Record<string, string>>>;

export type SessionData = {
  deviceProfile: DeviceProfile;
  token: Token;
  v1Token: V1Token | null;
  cookies: Cookies;
  mobile: string;
  nickname: string;
};

export type Session = SessionData & {
  schemaVersion: 1;
  version: number;
  updatedAt: number;
  lastRefreshedAt: number;
  lastRefreshStatus: 'never' | 'ok' | 'failed';
  lastRefreshErrorCode: number | null;
};

export type DoorLocationRecord = {
  deviceKey: string;
  deviceName: string;
  latitude: number;
  longitude: number;
  accuracyMeters: number;
  savedAt: string;
};

export type PreferencesData = {
  favoriteDevicesByProject: Record<string, string[]>;
  quickDeviceOrderByProject: Record<string, string[]>;
  doorLocations: Record<string, DoorLocationRecord>;
  disabledDoorLocationKeys: string[];
};

export type Preferences = PreferencesData & {
  schemaVersion: 1;
  version: number;
  updatedAt: number;
};

import { url } from '@kit.ArkTS';
import { rcp } from '@kit.RemoteCommunicationKit';
import { sonicoreString } from '../SonicoreStrings';

export interface SonicoreSession {
  token: string;
  refresh_token: string;
  session_token: string;
  user_id: string;
  username: string;
  role: string;
}

interface SonicoreTrackArtist {
  name?: string;
  role?: string;
  artist?: SonicoreArtistName;
}

interface SonicoreArtistName {
  name?: string;
}

interface SonicoreTrackAlbum {
  title?: string;
}

export interface SonicoreTrack {
  id: string;
  title: string;
  duration: number;
  artists?: SonicoreTrackArtist[];
  album?: string;
  albums?: SonicoreTrackAlbum[] | null;
  cover_image_id?: string | null;
  item_id?: string;
  track_id?: string;
}

interface SonicoreFavoriteStatus {
  favorites: Record<string, boolean>;
}

export interface SonicoreTrackPage {
  items: SonicoreTrack[];
  total: number;
}

export interface SonicoreCollection {
  id: string;
  name?: string;
  title?: string;
  track_count?: number;
  track_ids?: string[] | null;
  cover_image_id?: string | null;
  artist?: SonicoreTrackArtist;
  year?: number;
}

export interface SonicoreCollectionPage {
  items: SonicoreCollection[] | null;
  total: number;
}

export interface SonicoreCatalogSearch {
  albums: SonicoreCollection[] | null;
  artists: SonicoreCollection[] | null;
}

interface SonicoreTrackDetailPage {
  tracks: SonicoreTrack[] | null;
  total: number;
}

export class SonicoreUnauthorizedError extends Error {}

interface SonicoreHealthResponse {
  status: string;
  database: string;
  version: string;
}

interface SonicoreLoginBody {
  username: string;
  password: string;
}

interface SonicoreResponse {
  status: number;
  payload: string;
}

function parseResponse<T>(payload: string): T {
  try {
    const parsed: T = JSON.parse(payload);
    return parsed;
  } catch (_) {
    throw new Error(sonicoreString($r('app.string.err_response')));
  }
}

function hasText(text: string): boolean {
  return typeof text === 'string' && text.length > 0;
}

export function normalizeSonicoreUrl(input: string): string {
  const address: string = input.trim();
  if (!/^https?:\/\/[^/]/i.test(address) || /[\s\\?#]/.test(address) || /^https?:\/\/[^/]*@/i.test(address)) {
    throw new Error(sonicoreString($r('app.string.err_address_full')));
  }
  let parsed: url.URL;
  try {
    parsed = url.URL.parseURL(address);
  } catch (_) {
    throw new Error(sonicoreString($r('app.string.err_address')));
  }
  if (!parsed.hostname || parsed.username || parsed.password) {
    throw new Error(sonicoreString($r('app.string.err_address')));
  }
  const prefix: string = parsed.pathname.replace(/\/+$/, '').replace(/\/api$/, '');
  return parsed.origin + prefix;
}

export class SonicoreClient {
  static async isFavorite(address: string, token: string, id: string): Promise<boolean> {
    const result = await SonicoreClient.request<SonicoreFavoriteStatus>(address, token, 'user/favorites/check',
      JSON.stringify({ ids: [id] }));
    return result.favorites[id] === true;
  }

  static async setFavorite(address: string, token: string, id: string, favorite: boolean): Promise<void> {
    await SonicoreClient.request<Object>(address, token, `user/favorites/${favorite ? 'add' : 'remove'}`,
      JSON.stringify({ item_type: 'track', item_ids: [id] }));
  }

  static async listTracks(address: string, token: string, path: string): Promise<SonicoreTrackPage> {
    const result = await SonicoreClient.request<SonicoreTrackPage>(address, token, path);
    return SonicoreClient.normalizeTrackPage(result?.items, result?.total);
  }

  static async collectionTracks(address: string, token: string, path: string): Promise<SonicoreTrackPage> {
    const result = await SonicoreClient.request<SonicoreTrackDetailPage>(address, token, path);
    return SonicoreClient.normalizeTrackPage(result?.tracks, result?.total);
  }

  private static normalizeTrackPage(rows: SonicoreTrack[] | null | undefined,
    total: number | undefined): SonicoreTrackPage {
    if (total === undefined || !Number.isSafeInteger(total) || total < 0) {
      throw new Error(sonicoreString($r('app.string.err_track_format')));
    }
    const items = (rows ?? []).filter((track: SonicoreTrack): boolean => !!track &&
      hasText(track.track_id ?? track.item_id ?? track.id) && typeof track.title === 'string');
    return { items: items.map((track: SonicoreTrack): SonicoreTrack => ({
      id: track.track_id ?? track.item_id ?? track.id, title: track.title, duration: track.duration,
      artists: track.artists, album: track.album, albums: track.albums, cover_image_id: track.cover_image_id
    })), total: total };
  }

  static async request<T>(address: string, token: string, path: string, body?: string): Promise<T> {
    const response = await SonicoreClient.send(`${address}/api/${path}`, body === undefined ? 'GET' : 'POST',
      body, token);
    if (response.status === 401) {
      throw new SonicoreUnauthorizedError(sonicoreString($r('app.string.err_expired')));
    }
    if (response.status < 200 || response.status >= 300) {
      throw new Error(sonicoreString($r('app.string.err_request_http'), response.status));
    }
    return parseResponse<T>(response.payload);
  }

  static async refresh(address: string, credential: string): Promise<SonicoreSession> {
    const response = await SonicoreClient.send(`${address}/api/auth/refresh`, 'POST',
      JSON.stringify({ refresh_token: credential }));
    if (response.status === 401) {
      throw new SonicoreUnauthorizedError(sonicoreString($r('app.string.err_expired_login')));
    }
    if (response.status !== 200) {
      throw new Error(sonicoreString($r('app.string.err_restore_http'), response.status));
    }
    return SonicoreClient.parseAuth(response.payload);
  }

  static async revoke(address: string, credential: string): Promise<void> {
    await SonicoreClient.send(`${address}/api/auth/logout`, 'POST', JSON.stringify({ refresh_token: credential }));
  }

  static async checkServer(address: string): Promise<void> {
    const response: SonicoreResponse = await SonicoreClient.send(`${address}/api/health`, 'GET');
    if (response.status !== 200) {
      throw new Error(sonicoreString($r('app.string.err_connect_http'), response.status));
    }
    const health: SonicoreHealthResponse = parseResponse<SonicoreHealthResponse>(response.payload);
    if (!health || !hasText(health.version) || !hasText(health.database)) {
      throw new Error(sonicoreString($r('app.string.err_service_status')));
    }
    if (health.status !== 'ok' || health.database !== 'up') {
      throw new Error(sonicoreString($r('app.string.err_service_unavailable')));
    }
  }

  static async signIn(address: string, username: string, password: string): Promise<SonicoreSession> {
    const body: SonicoreLoginBody = { username: username, password: password };
    const response: SonicoreResponse = await SonicoreClient.send(`${address}/api/auth/login`, 'POST',
      JSON.stringify(body));
    if (response.status === 400 || response.status === 401) {
      throw new Error(sonicoreString($r('app.string.err_credentials')));
    }
    if (response.status === 429) {
      throw new Error(sonicoreString($r('app.string.err_login_rate')));
    }
    if (response.status !== 200) {
      throw new Error(sonicoreString($r('app.string.err_login_http'), response.status));
    }
    return SonicoreClient.parseAuth(response.payload);
  }

  private static parseAuth(payload: string): SonicoreSession {
    const auth: SonicoreSession = parseResponse<SonicoreSession>(payload);
    if (!auth || !hasText(auth.token) || !hasText(auth.refresh_token) || !hasText(auth.session_token) ||
      !hasText(auth.user_id) || !hasText(auth.username) || !hasText(auth.role)) {
      throw new Error(sonicoreString($r('app.string.err_session')));
    }
    return auth;
  }

  private static async send(endpoint: string, method: rcp.HttpMethod, content?: string,
    token?: string): Promise<SonicoreResponse> {
    const session: rcp.Session = rcp.createSession({
      requestConfiguration: { transfer: { autoRedirect: false, timeout: { connectMs: 8000, transferMs: 15000 } } }
    });
    try {
      const headers: rcp.RequestHeaders = token ? {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'User-Agent': 'Sonicore-HarmonyOS/1.0',
        'Authorization': `Bearer ${token}`
      } : {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'User-Agent': 'Sonicore-HarmonyOS/1.0'
      };
      const request: rcp.Request = new rcp.Request(endpoint, method, headers, content);
      const response: rcp.Response = await session.fetch(request);
      return { status: response.statusCode, payload: response.toString() ?? '' };
    } catch (_) {
      throw new Error(sonicoreString($r('app.string.err_network')));
    } finally {
      session.close();
    }
  }
}

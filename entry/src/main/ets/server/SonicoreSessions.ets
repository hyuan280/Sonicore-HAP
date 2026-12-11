import { util } from '@kit.ArkTS';
import { asset } from '@kit.AssetStoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { SonicoreClient, SonicoreSession, SonicoreUnauthorizedError } from './SonicoreClient';
import { sonicoreString } from '../SonicoreStrings';

export const sonicoreSessions: Map<string, SonicoreSession> = new Map<string, SonicoreSession>();
const refreshing = new Map<string, Promise<SonicoreSession | undefined>>();

function assetKey(address: string): asset.AssetMap {
  const digest = cryptoFramework.createMd('SHA256');
  digest.updateSync({ data: new util.TextEncoder().encodeInto(`sonicore:${address}`) });
  return new Map<asset.Tag, asset.Value>([[asset.Tag.ALIAS, digest.digestSync().data]]);
}

async function readCredential(address: string): Promise<string> {
  if (!address.startsWith('https://')) {
    return '';
  }
  const query = assetKey(address);
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
  try {
    const records = await asset.query(query);
    const secret = records[0]?.get(asset.Tag.SECRET);
    return secret instanceof Uint8Array ? util.TextDecoder.create('utf-8').decodeToString(secret) : '';
  } catch (error) {
    if (error.code === asset.ErrorCode.NOT_FOUND) {
      return '';
    }
    throw new Error(sonicoreString($r('app.string.err_read_credentials')));
  }
}

async function clearCredential(address: string): Promise<void> {
  if (!address.startsWith('https://')) {
    return;
  }
  try {
    await asset.remove(assetKey(address));
  } catch (error) {
    if (error.code !== asset.ErrorCode.NOT_FOUND) {
      throw new Error(sonicoreString($r('app.string.err_sign_out')));
    }
  }
}

export async function rememberSession(address: string, auth: SonicoreSession): Promise<void> {
  sonicoreSessions.set(address, auth);
  if (!address.startsWith('https://')) {
    return;
  }
  const attributes = assetKey(address);
  attributes.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(auth.refresh_token));
  attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
  attributes.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
  attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
  await asset.add(attributes);
}

async function rotateSession(address: string): Promise<SonicoreSession | undefined> {
  const credential = sonicoreSessions.get(address)?.refresh_token ?? await readCredential(address);
  if (!credential) {
    return undefined;
  }
  let auth: SonicoreSession;
  try {
    auth = await SonicoreClient.refresh(address, credential);
  } catch (error) {
    if (error instanceof SonicoreUnauthorizedError) {
      sonicoreSessions.delete(address);
      await clearCredential(address);
      return undefined;
    }
    throw new Error(error instanceof Error ? error.message : sonicoreString($r('app.string.err_restore')));
  }
  await rememberSession(address, auth);
  return auth;
}

export async function refreshSession(address: string): Promise<SonicoreSession | undefined> {
  const active = refreshing.get(address);
  if (active) {
    return active;
  }
  const pending = rotateSession(address);
  refreshing.set(address, pending);
  try {
    return await pending;
  } finally {
    refreshing.delete(address);
  }
}

export async function withSonicoreSession<T>(address: string, action: (auth: SonicoreSession) => Promise<T>): Promise<T> {
  const auth = sonicoreSessions.get(address) ?? await refreshSession(address);
  if (auth) {
    try {
      return await action(auth);
    } catch (error) {
      if (!(error instanceof SonicoreUnauthorizedError)) {
        throw new Error(error instanceof Error ? error.message : sonicoreString($r('app.string.err_request')));
      }
      const current = sonicoreSessions.get(address);
      if (current) {
        const next = current !== auth ? current : await refreshSession(address);
        if (next) {
          return await action(next);
        }
      }
    }
  }
  throw new SonicoreUnauthorizedError(sonicoreString($r('app.string.err_expired')));
}

export async function signOut(address: string, revokeRemote: boolean = true): Promise<void> {
  const pending = refreshing.get(address);
  if (pending) {
    await pending.catch(() => undefined);
  }
  const credential = revokeRemote ? (sonicoreSessions.get(address)?.refresh_token ?? await readCredential(address)) : '';
  await clearCredential(address);
  sonicoreSessions.delete(address);
  if (credential) {
    // The backend logout endpoint revokes all of this account's refresh tokens.
    await SonicoreClient.revoke(address, credential).catch(() => undefined);
  }
}

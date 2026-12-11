import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { SonicoreSession } from './SonicoreClient';
import { sonicoreString } from '../SonicoreStrings';

export function canDownloadSonicore(role?: string): boolean {
  return role === 'admin' || role === 'super_admin';
}

function downloadName(headers: rcp.ResponseHeaders): string {
  const key = Object.keys(headers).find((name: string): boolean => name.toLowerCase() === 'content-disposition');
  const raw = key ? headers[key] : undefined;
  const header = typeof raw === 'string' ? raw : raw?.[0] ?? '';
  const extended = /(?:^|;)\s*filename\*=UTF-8''([^;]+)/i.exec(header);
  const basic = /(?:^|;)\s*filename=(?:"((?:\\.|[^"\\])*)"|([^;]+))/i.exec(header);
  const name = extended ? decodeURIComponent(extended[1].trim()) :
    (basic?.[1]?.replace(/\\(.)/g, '$1') ?? basic?.[2] ?? '');
  const safe = name.replace(/[\\/:*?"<>|\x00-\x1f\x7f]/g, '_').trim().replace(/^\.+|\.+$/g, '');
  return safe || sonicoreString($r('app.string.download_audio_name'));
}

export async function saveSonicoreTrack(context: common.Context, address: string, auth: SonicoreSession,
  id: string): Promise<boolean> {
  if (!canDownloadSonicore(auth.role)) { throw new Error(sonicoreString($r('app.string.err_download_permission'))); }
  const endpoint = `${address}/api/s/${encodeURIComponent(auth.session_token)}/${encodeURIComponent(id)}`;
  const session = rcp.createSession({
    requestConfiguration: { transfer: { autoRedirect: false, timeout: { connectMs: 8000, transferMs: 300000 } } }
  });
  const temporary = `${context.cacheDir}/sonicore-${Date.now()}-${Math.random().toString(36).slice(2)}`;
  try {
    const probe = await session.fetch(new rcp.Request(endpoint, 'GET', { 'Range': 'bytes=0-0' }));
    if (probe.statusCode !== 206) { throw new Error(sonicoreString($r('app.string.err_download_original'))); }
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [downloadName(probe.headers)];
    const uris = await new picker.DocumentViewPicker(context).save(options);
    if (!uris[0]) { return false; }
    const result = await session.downloadToFile(endpoint, { kind: 'file', file: temporary });
    if (result.statusCode !== 200) { throw new Error(sonicoreString($r('app.string.err_download_original'))); }
    const destination = await fileIo.open(uris[0], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    try {
      await fileIo.copyFile(temporary, destination.fd);
    } finally {
      await fileIo.close(destination);
    }
    return true;
  } finally {
    session.close();
    try { await fileIo.unlink(temporary); } catch (_) {}
  }
}

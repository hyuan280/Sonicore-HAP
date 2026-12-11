import { rcp } from '@kit.RemoteCommunicationKit';
import { SonicoreTrack, SonicoreSession, SonicoreUnauthorizedError } from './SonicoreClient';
import { withSonicoreSession } from './SonicoreSessions';
import { sonicoreString } from '../SonicoreStrings';

export type SonicoreQuality = 'standard' | 'high' | 'lossless';

export class SonicoreAudio {
  static async cover(address: string, id: string): Promise<ArrayBuffer | undefined> {
    const connection = rcp.createSession({ requestConfiguration: {
      transfer: { autoRedirect: false, timeout: { connectMs: 8000, transferMs: 15000 } }
    } });
    try {
      return await withSonicoreSession<ArrayBuffer | undefined>(address, async (auth: SonicoreSession) => {
        const endpoint = `${address}/api/c/${encodeURIComponent(auth.session_token)}/${encodeURIComponent(id)}`;
        const response = await connection.fetch(new rcp.Request(`${endpoint}?size=256`, 'GET'));
        if (response.statusCode === 401) { throw new SonicoreUnauthorizedError(); }
        return response.statusCode === 200 ? response.body : undefined;
      });
    } finally {
      connection.close();
    }
  }

  private connection: rcp.Session = rcp.createSession({ requestConfiguration: {
    transfer: { autoRedirect: false, timeout: { connectMs: 8000, transferMs: 60000 } }
  } });
  private closed: boolean = false;

  close(): void {
    if (!this.closed) { this.closed = true; this.connection.close(); }
  }

  private async fetch(address: string, id: string, quality: SonicoreQuality,
    query: string): Promise<ArrayBuffer | undefined> {
    return withSonicoreSession<ArrayBuffer | undefined>(address, async (auth: SonicoreSession) => {
      const endpoint = `${address}/api/s/${encodeURIComponent(auth.session_token)}/${encodeURIComponent(id)}`;
      const response = await this.connection.fetch(new rcp.Request(`${endpoint}?quality=${quality}&${query}`, 'GET'));
      if (response.statusCode === 401) { throw new SonicoreUnauthorizedError(); }
      if (response.statusCode === 416 && query.startsWith('start=')) { return undefined; }
      if (response.statusCode !== 200 || !response.body || !response.body.byteLength) {
        throw new Error(sonicoreString($r('app.string.err_audio_segment'), response.statusCode));
      }
      return response.body;
    });
  }

  async load(address: string, track: SonicoreTrack, quality: SonicoreQuality,
    progress: (ratio: number) => void): Promise<Uint8Array> {
    if (!Number.isFinite(track.duration) || track.duration <= 0) {
      throw new Error(sonicoreString($r('app.string.err_duration')));
    }
    const init = await this.fetch(address, track.id, quality, 'init=1');
    if (!init) { throw new Error(sonicoreString($r('app.string.err_audio_init'))); }
    const parts: Uint8Array[] = [new Uint8Array(init)];
    let size = init.byteLength;
    let lastSequence = -1;
    // Adjacent Sonicore responses both include the boundary fragment. Keep it once.
    for (let start = 0; start < track.duration + 1; start += 25) {
      const chunk = await this.fetch(address, track.id, quality, `start=${start}&duration=25`);
      if (!chunk) { break; }
      const view = new DataView(chunk);
      let fragment = -1;
      let sequence = -1;
      for (let offset = 0; offset + 8 <= view.byteLength;) {
        const length = view.getUint32(offset);
        const kind = view.getUint32(offset + 4);
        if (length < 8 || offset + length > view.byteLength) {
          throw new Error(sonicoreString($r('app.string.err_audio_format')));
        }
        if (kind === 0x6D6F6F66 && length >= 24 && view.getUint32(offset + 12) === 0x6D666864) {
          fragment = offset;
          sequence = view.getUint32(offset + 20);
        } else if (kind === 0x6D646174 && fragment >= 0 && sequence > lastSequence) {
          const end = offset + length;
          const bytes = new Uint8Array(chunk, fragment, end - fragment);
          size += bytes.byteLength;
          if (size > 32 * 1024 * 1024) { throw new Error(sonicoreString($r('app.string.err_audio_limit'))); }
          parts.push(bytes);
          lastSequence = sequence;
          fragment = -1;
        }
        offset += length;
      }
      progress(Math.min(1, (start + 25) / track.duration));
    }
    if (parts.length === 1) { throw new Error(sonicoreString($r('app.string.err_audio_empty'))); }
    const bytes = new Uint8Array(size);
    let offset = 0;
    for (const part of parts) { bytes.set(part, offset); offset += part.byteLength; }
    return bytes;
  }
}

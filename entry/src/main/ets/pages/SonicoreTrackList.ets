import { SonicoreClient, SonicoreCollection, SonicoreSession, SonicoreTrack } from '../server/SonicoreClient';
import { sonicoreSessions, withSonicoreSession } from '../server/SonicoreSessions';
import { canDownloadSonicore, saveSonicoreTrack } from '../server/SonicoreDownload';
import { sonicoreString } from '../SonicoreStrings';

interface SonicorePickerPlaylists {
  items: SonicoreCollection[] | null;
}

@Component
export struct SonicoreArtwork {
  @Prop serverAddress: string = '';
  @Prop coverId: string = '';
  @Prop roundCover: boolean = false;

  private coverSource(): ResourceStr {
    const token = sonicoreSessions.get(this.serverAddress)?.session_token ?? '';
    if (!this.coverId || !token) { return $r('app.media.artwork_fallback'); }
    return `${this.serverAddress}/api/c/${encodeURIComponent(token)}/${encodeURIComponent(this.coverId)}?size=128`;
  }

  build() {
    Image(this.coverSource()).alt($r('app.media.artwork_fallback')).objectFit(ImageFit.Cover)
      .width(44).height(44).borderRadius(this.roundCover ? 22 : 6).clip(true).draggable(false)
  }
}

@Component
export struct SonicoreTrackList {
  @Prop tracks: SonicoreTrack[] = [];
  @Prop serverAddress: string = '';
  @Prop trackContext: string = '';
  @Prop enableTrackMenu: boolean = false;
  onPlay: (trackId: string) => void = () => {};
  onQueue: (track: SonicoreTrack) => boolean = () => false;
  @State private pickerShown: boolean = false;
  @State private pickerItems: SonicoreCollection[] = [];
  @State private pickerMessage: string = '';
  @State private actionBusy: boolean = false;
  @State private pickerTrackId: string = '';

  private notify(message: Resource): void {
    this.getUIContext().getPromptAction().showToast({ message });
  }

  private async pickPlaylist(id: string): Promise<void> {
    if (this.actionBusy) { return; }
    this.actionBusy = true;
    this.pickerTrackId = id;
    this.pickerItems = [];
    this.pickerMessage = sonicoreString($r('app.string.loading'));
    this.pickerShown = true;
    try {
      const result = await withSonicoreSession<SonicorePickerPlaylists>(this.serverAddress, (auth: SonicoreSession) =>
        SonicoreClient.request<SonicorePickerPlaylists>(this.serverAddress, auth.token, 'user/playlists'));
      this.pickerItems = result.items ?? [];
      this.pickerMessage = this.pickerItems.length ? '' : sonicoreString($r('app.string.no_playlists'));
    } catch (_) {
      this.pickerMessage = sonicoreString($r('app.string.err_playlists'));
    } finally {
      this.actionBusy = false;
    }
  }

  private async addToPlaylist(playlistId: string): Promise<void> {
    if (this.actionBusy) { return; }
    this.actionBusy = true;
    this.pickerMessage = '';
    const id = this.pickerTrackId;
    try {
      await withSonicoreSession<Object>(this.serverAddress, (auth: SonicoreSession) =>
        SonicoreClient.request<Object>(this.serverAddress, auth.token,
          `user/playlists/${encodeURIComponent(playlistId)}/tracks/add`, JSON.stringify({ track_ids: [id] })));
      this.pickerShown = false;
      this.notify($r('app.string.added_playlist'));
    } catch (_) {
      this.pickerMessage = sonicoreString($r('app.string.err_add_playlist'));
    } finally {
      this.actionBusy = false;
    }
  }

  private async toggleFavorite(id: string): Promise<void> {
    if (this.actionBusy) { return; }
    this.actionBusy = true;
    try {
      const favorite = await withSonicoreSession<boolean>(this.serverAddress, async (auth: SonicoreSession) => {
        const next = !(await SonicoreClient.isFavorite(this.serverAddress, auth.token, id));
        await SonicoreClient.setFavorite(this.serverAddress, auth.token, id, next);
        return next;
      });
      this.notify(favorite ? $r('app.string.favorited') : $r('app.string.unfavorited'));
    } catch (_) {
      this.notify($r('app.string.err_favorite'));
    } finally {
      this.actionBusy = false;
    }
  }

  private async download(id: string): Promise<void> {
    const context = this.getUIContext().getHostContext();
    const auth = sonicoreSessions.get(this.serverAddress);
    if (this.actionBusy || !context || !auth || !canDownloadSonicore(auth.role)) { return; }
    this.actionBusy = true;
    try {
      if (await saveSonicoreTrack(context, this.serverAddress, auth, id)) { this.notify($r('app.string.download_complete')); }
    } catch (_) {
      this.notify($r('app.string.err_download'));
    } finally {
      this.actionBusy = false;
    }
  }

  @Builder
  private playlistPicker() {
    Column({ space: 12 }) {
      Text($r('app.string.add_playlist')).fontSize(20).fontWeight(FontWeight.Bold)
      if (this.pickerMessage) { Text(this.pickerMessage).fontColor('#52665D') }
      Scroll() {
        Column({ space: 8 }) {
          ForEach(this.pickerItems, (item: SonicoreCollection) => {
            Button(item.track_ids?.includes(this.pickerTrackId) ?
              $r('app.string.playlist_already_added', item.name ?? item.id) : (item.name ?? item.id))
              .width('100%').enabled(!this.actionBusy && !item.track_ids?.includes(this.pickerTrackId))
              .onClick(() => { this.addToPlaylist(item.id); })
          }, (item: SonicoreCollection): string => item.id)
        }.width('100%')
      }.width('100%').layoutWeight(1)
      Button($r('app.string.close')).onClick(() => { this.pickerShown = false; })
    }.width('100%').height('100%').padding(18)
  }

  @Builder
  private trackMenu(track: SonicoreTrack) {
    Menu() {
      MenuItem({ content: $r('app.string.add_queue') }).onClick(() => {
        this.notify(this.onQueue(track) ? $r('app.string.added_queue') : $r('app.string.already_queued'));
      })
      MenuItem({ content: $r('app.string.add_playlist') }).onClick(() => { this.pickPlaylist(track.id); })
      MenuItem({ content: $r('app.string.toggle_favorite') }).onClick(() => { this.toggleFavorite(track.id); })
      if (canDownloadSonicore(sonicoreSessions.get(this.serverAddress)?.role)) {
        MenuItem({ content: $r('app.string.download_original') }).onClick(() => { this.download(track.id); })
      }
    }
  }

  private subtitle(track: SonicoreTrack): string {
    const artists: string[] = [];
    for (const artist of track.artists ?? []) {
      if (this.enableTrackMenu && artist?.role !== 'performer') { continue; }
      const name = artist?.name?.trim() || artist?.artist?.name?.trim() || '';
      if (name) { artists.push(name); }
    }
    const artistLine = artists.join(' / ');
    const albumLine = track.albums?.[0]?.title?.trim() || track.album?.trim() || '';
    if (this.trackContext === 'albums') { return artistLine; }
    if (this.trackContext === 'artists') { return albumLine; }
    return artistLine && albumLine ? `${artistLine} · ${albumLine}` : artistLine || albumLine;
  }

  build() {
    Column({ space: 4 }) {
      ForEach(this.tracks, (track: SonicoreTrack) => {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 12 }) {
            SonicoreArtwork({ serverAddress: this.serverAddress, coverId: track.cover_image_id ?? '' })
            Column({ space: 4 }) {
              Text(track.title).fontSize(16).fontColor('#14251F').maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.subtitle(track)) {
                Text(this.subtitle(track)).fontSize(13).fontColor('#52665D').maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            Image($r('app.media.track_play')).width(24).height(24).draggable(false)
          }.width('100%')
        }.width('100%').padding({ left: 10, right: 12, top: 8, bottom: 8 })
          .borderRadius(8).backgroundColor('#FFFFFF').accessibilityText($r('app.string.play_track', track.title))
          .onClick(() => { this.onPlay(track.id); })
          .bindContextMenu(this.enableTrackMenu ? this.trackMenu(track) : undefined, ResponseType.LongPress,
            { preview: MenuPreviewMode.IMAGE })
      }, (track: SonicoreTrack, index: number): string => `${track.id}:${index}`)
    }.width('100%').bindSheet($$this.pickerShown, this.playlistPicker(), { height: SheetSize.MEDIUM })
  }
}

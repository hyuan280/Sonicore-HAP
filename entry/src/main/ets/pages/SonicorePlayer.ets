import { media } from '@kit.MediaKit';
import { image } from '@kit.ImageKit';
import { common, wantAgent } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { SonicoreClient, SonicoreSession, SonicoreTrack } from '../server/SonicoreClient';
import { SonicoreAudio, SonicoreQuality } from '../server/SonicoreAudio';
import { withSonicoreSession } from '../server/SonicoreSessions';
import { sonicoreString } from '../SonicoreStrings';

@Component
export struct SonicorePlayer {
  @Prop serverAddress: string = '';
  @Prop queue: SonicoreTrack[] = [];
  @Prop playRequest: string = '';
  @Prop @Watch('requestChanged') playRevision: number = 0;
  @State private index: number = -1;
  @State private title: string = '';
  @State private album: string = '';
  @State private coverArt: image.PixelMap | undefined = undefined;
  @State private repeat: number = 0;
  @State private quality: SonicoreQuality = 'standard';
  @State private favorite: boolean = false;
  @State private favoriteKnown: boolean = false;
  @State private favoriteBusy: boolean = false;
  @State private favoriteMessage: string = '';
  @State private positionMs: number = 0;
  @State private durationMs: number = 0;
  @State private playing: boolean = false;
  @State private ready: boolean = false;
  @State private loading: boolean = false;
  @State private dragging: boolean = false;
  @State private progress: number = 0;
  @State private message: string = '';
  private generation: number = 0;
  private disposed: boolean = false;
  private trackId: string = '';
  private trackRevision: number = 0;
  private favoriteWrite: Promise<void> = Promise.resolve();
  private resumeMs: number = 0;
  private autoPlay: boolean = true;
  private historyRecorded: boolean = false;
  private player?: media.AVPlayer;
  private source?: SonicoreAudio;
  private mediaContext?: common.UIAbilityContext;
  private mediaSession?: avSession.AVSession;
  private mediaWork: Promise<void> = Promise.resolve();
  private backgroundWork: Promise<void> = Promise.resolve();
  private backgroundActive: boolean = false;
  private mediaPending: boolean = false;
  private playbackDirty: boolean = false;
  private metadataDirty: boolean = true;
  private mediaState: avSession.PlaybackState = avSession.PlaybackState.PLAYBACK_STATE_IDLE;
  private lastPositionUpdate: number = 0;
  private mediaPositionMs: number = 0;
  private artist: string = '';

  aboutToDisappear(): void {
    this.disposed = true;
    this.generation++;
    this.trackRevision++;
    this.dispose();
    this.syncBackground(false);
    this.mediaWork = this.mediaWork.then(async () => {
      const session = this.mediaSession;
      this.mediaSession = undefined;
      await session?.destroy();
    }).catch(() => {});
  }

  private async ensureMediaSession(context: common.UIAbilityContext): Promise<avSession.AVSession | undefined> {
    if (this.mediaSession) { return this.mediaSession; }
    const session = await avSession.createAVSession(context, sonicoreString($r('app.string.EntryAbility_label')), 'audio');
    try {
      session.on('play', () => { if (!this.disposed) { this.setPlaying(true); } });
      session.on('pause', () => { if (!this.disposed) { this.setPlaying(false); } });
      session.on('seek', (time: number) => { if (!this.disposed) { this.seekTo(time); } });
      session.on('playPrevious', () => { if (!this.disposed) { this.previous(); } });
      session.on('playNext', () => { if (!this.disposed) { this.next(); } });
      await session.activate();
      this.mediaSession = session;
      this.metadataDirty = true;
      return session;
    } catch (_) {
      await session.destroy().catch(() => {});
      return undefined;
    }
  }

  private syncMedia(metadata: boolean = false): void {
    if (metadata) { this.metadataDirty = true; }
    this.playbackDirty = true;
    if (this.disposed || this.mediaPending || !this.mediaContext || !this.trackId) { return; }
    const context = this.mediaContext;
    this.mediaPending = true;
    this.mediaWork = this.mediaWork.then(async () => {
      try {
        if (this.disposed) { return; }
        const session = await this.ensureMediaSession(context);
        if (!session || this.disposed) { return; }
        if (this.metadataDirty) {
          this.metadataDirty = false;
          const data: avSession.AVMetadata = {
            assetId: this.trackId, title: this.title, artist: this.artist, album: this.album,
            duration: this.durationMs
          };
          if (this.coverArt) { data.mediaImage = this.coverArt; }
          await session.setAVMetadata(data).catch(() => {
            if (data.mediaImage && data.assetId === this.trackId) {
              data.mediaImage = undefined;
              return session.setAVMetadata(data);
            }
            return Promise.resolve();
          }).catch(() => {});
        }
        if (this.disposed) { return; }
        this.playbackDirty = false;
        await session.setAVPlaybackState({
          state: this.mediaState, speed: 1,
          position: { elapsedTime: this.mediaPositionMs, updateTime: Date.now() }
        });
      } catch (_) {
      } finally {
        this.mediaPending = false;
        if (this.mediaSession && (this.metadataDirty || this.playbackDirty)) { this.syncMedia(); }
      }
    });
  }

  private syncBackground(playing: boolean): void {
    const context = this.mediaContext;
    if (!context) { return; }
    this.backgroundWork = this.backgroundWork.then(async () => {
      if (!playing) {
        if (this.backgroundActive) {
          await backgroundTaskManager.stopBackgroundRunning(context);
          this.backgroundActive = false;
        }
        return;
      }
      if (this.disposed || !this.playing || this.backgroundActive) { return; }
      await this.mediaWork;
      if (!this.mediaSession || this.disposed || !this.playing) { return; }
      const launchAgent = await wantAgent.getWantAgent({
        wants: [{ bundleName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name }],
        operationType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      if (this.disposed || !this.playing) { return; }
      await backgroundTaskManager.startBackgroundRunning(context, backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK,
        launchAgent);
      this.backgroundActive = true;
    }).catch(() => {});
  }

  private requestChanged(): void {
    const revision = this.playRevision;
    Promise.resolve().then(() => {
      if (!this.disposed && this.playRevision === revision) {
        this.open(this.queue.findIndex((track: SonicoreTrack): boolean => track.id === this.playRequest));
      }
    });
  }

  private dispose(): void {
    this.source?.close();
    this.source = undefined;
    const player = this.player;
    this.player = undefined;
    player?.release().catch(() => {});
  }

  private fail(generation: number, message: string): void {
    if (generation !== this.generation) { return; }
    this.generation++;
    this.dispose();
    this.loading = false;
    this.ready = false;
    this.playing = false;
    this.mediaState = avSession.PlaybackState.PLAYBACK_STATE_ERROR;
    this.syncBackground(false);
    this.syncMedia();
    this.message = this.quality === 'standard' ? message : sonicoreString($r('app.string.retry_standard'), message);
  }

  private async loadCover(id: string, revision: number): Promise<void> {
    try {
      const bytes = await SonicoreAudio.cover(this.serverAddress, id);
      if (!bytes?.byteLength || revision !== this.trackRevision) { return; }
      const source = image.createImageSource(bytes);
      try {
        const cover = await source.createPixelMap();
        if (revision === this.trackRevision) { this.coverArt = cover; this.syncMedia(true); }
        else { await cover.release(); }
      } finally {
        await source.release();
      }
    } catch (_) {}
  }

  private async refreshFavorite(): Promise<void> {
    const revision = this.trackRevision;
    const id = this.trackId;
    this.favoriteBusy = true;
    this.favoriteMessage = '';
    try {
      await this.favoriteWrite;
      if (revision !== this.trackRevision) { return; }
      const favorite = await withSonicoreSession<boolean>(this.serverAddress, (auth: SonicoreSession) =>
        SonicoreClient.isFavorite(this.serverAddress, auth.token, id));
      if (revision === this.trackRevision) { this.favorite = favorite; this.favoriteKnown = true; }
    } catch (_) {
      if (revision === this.trackRevision) { this.favoriteMessage = sonicoreString($r('app.string.err_favorite_read')); }
    } finally {
      if (revision === this.trackRevision) { this.favoriteBusy = false; }
    }
  }

  private async toggleFavorite(): Promise<void> {
    if (this.favoriteBusy || !this.trackId) { return; }
    if (!this.favoriteKnown) { await this.refreshFavorite(); return; }
    const revision = this.trackRevision;
    const id = this.trackId;
    const favorite = !this.favorite;
    this.favoriteBusy = true;
    this.favoriteMessage = '';
    const pending = withSonicoreSession<void>(this.serverAddress, (auth: SonicoreSession) =>
      SonicoreClient.setFavorite(this.serverAddress, auth.token, id, favorite));
    this.favoriteWrite = pending.catch(() => {});
    try {
      await pending;
      if (revision === this.trackRevision) { this.favorite = favorite; }
    } catch (_) {
      if (revision === this.trackRevision) {
        this.favoriteKnown = false;
        this.favoriteMessage = sonicoreString($r('app.string.err_favorite'));
      }
    } finally {
      if (revision === this.trackRevision) { this.favoriteBusy = false; }
    }
  }

  private changeQuality(quality: SonicoreQuality): void {
    if (quality === this.quality) { return; }
    this.quality = quality;
    if (this.index >= 0) { this.open(this.index, true); }
  }

  private async open(index: number, reload: boolean = false): Promise<void> {
    const track = this.queue[index];
    if (!track) { return; }
    if (!reload || track.id !== this.trackId) {
      this.resumeMs = 0;
      this.autoPlay = true;
      this.historyRecorded = false;
    } else if (this.ready) {
      this.resumeMs = this.durationMs > this.positionMs ? this.positionMs : 0;
      this.autoPlay = this.playing;
    }
    const resumeMs = this.resumeMs;
    const autoPlay = this.autoPlay;
    const quality = this.quality;
    const codec = quality === 'lossless' ? 'FLAC/MP4' : 'AAC/MP4';
    const generation = ++this.generation;
    this.dispose();
    this.index = index;
    this.title = track.title;
    this.album = track.albums?.[0]?.title || track.album || '';
    this.artist = (track.artists ?? []).map((artist): string => artist.name ?? '').filter((name: string) =>
      name.length > 0).join(' / ');
    if (track.id !== this.trackId) {
      this.trackId = track.id;
      this.trackRevision++;
      this.coverArt = undefined;
      this.favorite = false;
      this.favoriteKnown = false;
      if (track.cover_image_id) { this.loadCover(track.cover_image_id, this.trackRevision); }
      this.refreshFavorite();
    }
    this.positionMs = resumeMs;
    this.mediaPositionMs = resumeMs;
    this.durationMs = Number.isFinite(track.duration) ? Math.max(0, Math.round(track.duration * 1000)) : 0;
    this.progress = 0;
    this.ready = false;
    this.playing = false;
    this.dragging = false;
    this.loading = true;
    this.message = '';
    this.mediaContext = this.mediaContext ?? this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    this.mediaState = avSession.PlaybackState.PLAYBACK_STATE_BUFFERING;
    this.syncBackground(false);
    this.syncMedia(true);
    try {
      const source = new SonicoreAudio();
      this.source = source;
      const bytes = await source.load(this.serverAddress, track, quality, (ratio: number) => {
        if (generation === this.generation) { this.progress = ratio; }
      });
      source.close();
      if (generation !== this.generation) { return; }
      const player = await media.createAVPlayer();
      if (generation !== this.generation) { await player.release(); return; }
      this.player = player;
      player.on('stateChange', (state: media.AVPlayerState) => {
        if (this.player !== player) { return; }
        this.playing = state === 'playing';
        if (state === 'playing') {
          this.mediaState = avSession.PlaybackState.PLAYBACK_STATE_PLAY;
        } else if (state === 'prepared' || state === 'paused') {
          this.mediaState = avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
        } else if (state === 'completed') {
          this.mediaState = avSession.PlaybackState.PLAYBACK_STATE_COMPLETED;
          this.positionMs = this.durationMs;
          this.mediaPositionMs = this.durationMs;
        } else if (state === 'stopped') {
          this.mediaState = avSession.PlaybackState.PLAYBACK_STATE_STOP;
          this.ready = false;
        }
        if (state !== 'initialized') {
          this.syncMedia(state === 'prepared');
          this.syncBackground(this.playing);
        }
        if (state === 'initialized') {
          player.prepare().catch(() => { this.fail(generation, sonicoreString($r('app.string.err_codec_parse'), codec)); });
        } else if (state === 'prepared') {
          this.durationMs = player.duration > 0 ? player.duration : Math.round(track.duration * 1000);
          player.loop = this.repeat === 2;
          this.ready = true;
          this.loading = false;
          if (resumeMs > 0) { player.seek(Math.min(resumeMs, Math.max(0, this.durationMs - 1))); }
          if (autoPlay) {
            player.play().catch(() => { this.fail(generation, sonicoreString($r('app.string.err_codec_play'), codec)); });
          }
        } else if (state === 'playing' && !this.historyRecorded) {
          this.historyRecorded = true;
          withSonicoreSession<Object>(this.serverAddress, (auth: SonicoreSession) => SonicoreClient.request<Object>(
            this.serverAddress, auth.token, 'user/history/add', JSON.stringify({ track_id: track.id, position: 0 })))
            .catch(() => {});
        } else if (state === 'completed') {
          if (this.repeat === 2) { this.open(index); }
          else if (index + 1 < this.queue.length) { this.open(index + 1); }
          else if (this.repeat === 1) { this.open(0); }
        }
      });
      player.on('timeUpdate', (time: number) => {
        if (this.player !== player) { return; }
        this.mediaPositionMs = time;
        if (!this.dragging) { this.positionMs = time; }
        const now = Date.now();
        if (now - this.lastPositionUpdate >= 1000) {
          this.lastPositionUpdate = now;
          this.syncMedia();
        }
      });
      player.on('seekDone', (time: number) => {
        if (this.player !== player) { return; }
        this.mediaPositionMs = time;
        if (!this.dragging) { this.positionMs = time; }
        this.syncMedia();
      });
      player.on('error', () => { this.fail(generation, sonicoreString($r('app.string.err_codec_play'), codec)); });
      player.dataSrc = {
        fileSize: bytes.byteLength,
        callback: (buffer: ArrayBuffer, length: number, pos?: number): number => {
          const start = pos ?? 0;
          if (start < 0 || start >= bytes.byteLength) { return -1; }
          const count = Math.min(length, buffer.byteLength, bytes.byteLength - start);
          new Uint8Array(buffer).set(bytes.subarray(start, start + count));
          return count;
        }
      };
    } catch (error) {
      this.fail(generation, error instanceof Error ? error.message : sonicoreString($r('app.string.err_track')));
    }
  }

  private previous(): void {
    if (this.index > 0) { this.open(this.index - 1); }
    else if (this.index === 0 && this.repeat === 1) { this.open(this.queue.length - 1); }
  }

  private next(): void {
    if (this.index >= 0 && this.queue.length > 0 && (this.index + 1 < this.queue.length || this.repeat === 1)) {
      this.open((this.index + 1) % this.queue.length);
    }
  }

  private seekTo(time: number): void {
    if (!this.player || !this.ready || !Number.isFinite(time)) { return; }
    try {
      this.player.seek(Math.round(Math.min(this.durationMs, Math.max(0, time))));
    } catch (_) {}
  }

  private async setPlaying(playing: boolean): Promise<void> {
    const player = this.player;
    const generation = this.generation;
    if (!player || !this.ready || this.playing === playing) { return; }
    try {
      if (this.playing) {
        await player.pause();
      } else if (player.state === 'completed') {
        this.open(this.index);
      } else {
        await player.play();
      }
    } catch (_) { this.fail(generation, sonicoreString($r('app.string.err_play_state'))); }
  }

  private clock(ms: number): string {
    const seconds = Math.floor(Math.max(0, ms) / 1000);
    return `${Math.floor(seconds / 60)}:${(seconds % 60).toString().padStart(2, '0')}`;
  }

  build() {
    Column({ space: 10 }) {
      Text($r('app.string.now_playing')).fontSize(30).fontWeight(FontWeight.Bold).fontColor('#14251F')
      Row({ space: 12 }) {
        if (this.coverArt) {
          Image(this.coverArt).width(64).height(64).objectFit(ImageFit.Cover).borderRadius(8)
        } else if (this.index >= 0) {
          Image($r('app.media.nav_songs')).width(64).height(64).padding(18)
            .backgroundColor('#D1E8DD').borderRadius(8)
        }
        Column({ space: 4 }) {
          Text(this.title || $r('app.string.choose_track')).fontSize(22).fontColor('#13654C').maxLines(2)
          if (this.album) {
            Text(this.album).fontSize(14).fontColor('#52665D').maxLines(1)
          }
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }.width('100%')
      if (this.loading) {
        Text($r('app.string.buffering', `${Math.floor(this.progress * 100)}%`)).fontColor('#52665D')
      }
      if (this.message) {
        Text(this.message).fontColor('#A42121')
        Button($r('app.string.retry')).onClick(() => { this.open(this.index, true); })
      }
      Slider({ value: this.positionMs, min: 0, max: Math.max(1, this.durationMs), step: 1 })
        .enabled(this.ready).width('100%').accessibilityText($r('app.string.play_progress'))
        .onChange((value: number, mode: SliderChangeMode) => {
          this.positionMs = value;
          this.dragging = mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving;
          if (!this.dragging) { this.seekTo(value); }
        })
      Row() {
        Text(this.clock(this.positionMs))
        Text(this.clock(this.durationMs))
      }.width('100%').justifyContent(FlexAlign.SpaceBetween)
      Row({ space: 10 }) {
        Button($r('app.string.previous_track')).enabled(this.index > 0 || (this.index === 0 && this.repeat === 1))
          .onClick(() => { this.previous(); })
        Button(this.playing ? $r('app.string.pause') : $r('app.string.play'))
          .enabled(this.ready).onClick(() => { this.setPlaying(!this.playing); })
        Button($r('app.string.next_track')).enabled(this.index >= 0 && (this.index + 1 < this.queue.length || this.repeat === 1))
          .onClick(() => { this.next(); })
      }.width('100%').justifyContent(FlexAlign.Center)
      Row({ space: 8 }) {
        Button(this.repeat === 0 ? $r('app.string.play_in_order') :
          this.repeat === 1 ? $r('app.string.repeat_all') : $r('app.string.repeat_one'))
          .layoutWeight(1).onClick(() => {
            this.repeat = (this.repeat + 1) % 3;
            if (this.ready && this.player) { this.player.loop = this.repeat === 2; }
          })
        Button(!this.favoriteKnown ? $r('app.string.check_favorite') :
          this.favorite ? $r('app.string.unfavorite') : $r('app.string.favorite'))
          .layoutWeight(1).enabled(this.index >= 0 && !this.favoriteBusy).onClick(() => { this.toggleFavorite(); })
      }.width('100%')
      if (this.favoriteMessage) {
        Text(this.favoriteMessage).fontColor('#A42121')
      }
      Row({ space: 6 }) {
        Button($r('app.string.standard')).layoutWeight(1).enabled(this.quality !== 'standard')
          .onClick(() => { this.changeQuality('standard'); })
        Button($r('app.string.high_quality')).layoutWeight(1).enabled(this.quality !== 'high')
          .onClick(() => { this.changeQuality('high'); })
        Button($r('app.string.lossless')).layoutWeight(1).enabled(this.quality !== 'lossless')
          .onClick(() => { this.changeQuality('lossless'); })
      }.width('100%')
      Text(this.queue.length ? $r('app.string.queue_count', this.queue.length) : $r('app.string.empty_queue'))
        .fontColor('#52665D')
      Scroll() {
        Column({ space: 6 }) {
          ForEach(this.queue, (track: SonicoreTrack, index: number) => {
            Button(`${index + 1}. ${track.title}`).width('100%').fontColor(this.index === index ? '#13654C' : '#14251F')
              .backgroundColor(this.index === index ? '#D1E8DD' : '#FFFFFF').onClick(() => { this.open(index); })
          }, (track: SonicoreTrack, index: number): string => `${track.id}:${index}`)
        }.width('100%')
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').padding(18).alignItems(HorizontalAlign.Start)
  }
}

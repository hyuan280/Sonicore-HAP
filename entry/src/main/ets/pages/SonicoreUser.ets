import { i18n } from '@kit.LocalizationKit';
import { sonicoreString } from '../SonicoreStrings';
import { SonicoreClient, SonicoreCollection, SonicoreSession, SonicoreTrack,
  SonicoreTrackPage } from '../server/SonicoreClient';
import { sonicoreSessions, withSonicoreSession } from '../server/SonicoreSessions';
import { SonicoreTrackList } from './SonicoreTrackList';

interface SonicorePlaylistList {
  items: SonicoreCollection[] | null;
}

@Component
export struct SonicoreUser {
  @Prop serverAddress: string = '';
  onPlay: (tracks: SonicoreTrack[], trackId: string) => void = () => {};
  onSignOut: () => void = () => {};
  onManageServers: () => void = () => {};
  @State private section: string = '';
  @State private tracks: SonicoreTrack[] = [];
  @State private currentPage: number = 1;
  @State private total: number = 0;
  @State private busy: boolean = false;
  @State private message: string = '';
  @State private confirming: boolean = false;
  @State private settingsShown: boolean = false;
  @State private languageStatus: number = 0;
  @State private playlists: SonicoreCollection[] = [];
  @State private playlist: SonicoreCollection | undefined = undefined;
  private revision: number = 0;

  aboutToDisappear(): void { this.revision++; }

  private async load(section: string, page: number, playlist?: SonicoreCollection): Promise<void> {
    const revision = ++this.revision;
    this.section = section;
    this.playlist = playlist;
    this.playlists = [];
    this.tracks = [];
    this.total = 0;
    this.currentPage = page;
    this.busy = true;
    this.message = '';
    try {
      if (section === 'playlists' && !playlist) {
        const result = await withSonicoreSession<SonicorePlaylistList>(this.serverAddress, (auth: SonicoreSession) =>
          SonicoreClient.request<SonicorePlaylistList>(this.serverAddress, auth.token, 'user/playlists'));
        if (revision !== this.revision) { return; }
        this.playlists = result.items ?? [];
        this.total = this.playlists.length;
      } else {
        const paging = `page=${page}&per_page=30`;
        const filter = section === 'favorites' ? 'type=track' : 'sort=recent';
        const result = await withSonicoreSession<SonicoreTrackPage>(this.serverAddress, (auth: SonicoreSession) =>
          playlist ? SonicoreClient.collectionTracks(this.serverAddress, auth.token,
            `user/playlists/${encodeURIComponent(playlist.id)}?${paging}`) :
            SonicoreClient.listTracks(this.serverAddress, auth.token, `user/${section}/list?${filter}&${paging}`));
        if (revision !== this.revision) { return; }
        this.tracks = result.items;
        this.total = result.total;
      }
    } catch (error) {
      if (revision === this.revision) {
        this.message = error instanceof Error ? error.message : sonicoreString($r('app.string.err_user'));
      }
    } finally {
      if (revision === this.revision) { this.busy = false; }
    }
  }

  private accountName(): string { return sonicoreSessions.get(this.serverAddress)?.username ?? ''; }

  private setLanguage(language: string): void {
    try {
      i18n.System.setAppPreferredLanguage(language);
      this.languageStatus = language === 'default' ? 1 : 0;
    } catch (_) {
      this.languageStatus = 2;
    }
  }

  @Builder
  private languageOption(label: Resource, language: string) {
    Button(label).width('100%')
      .onClick(() => { this.setLanguage(language); })
  }

  build() {
    Column({ space: 12 }) {
      if (this.settingsShown) {
        Text($r('app.string.settings')).fontSize(30).fontWeight(FontWeight.Bold)
        Text($r('app.string.interface_language')).fontSize(18)
        this.languageOption($r('app.string.follow_system'), 'default')
        this.languageOption($r('app.string.language_zh'), 'zh-Hans')
        this.languageOption($r('app.string.language_en'), 'en')
        if (this.languageStatus === 1) {
          Text($r('app.string.language_restart'))
        } else if (this.languageStatus === 2) {
          Text($r('app.string.err_language'))
        }
        Button($r('app.string.back')).onClick(() => { this.settingsShown = false; })
      } else {
      Text($r('app.string.my_account')).fontSize(30).fontWeight(FontWeight.Bold).fontColor('#14251F')
      Text(this.accountName()).fontSize(18).fontColor('#13654C')
      Text(this.serverAddress).fontSize(13).fontColor('#52665D')
      Row({ space: 8 }) {
        Button($r('app.string.favorite_tracks')).layoutWeight(1).onClick(() => { this.load('favorites', 1); })
        Button($r('app.string.history')).layoutWeight(1).onClick(() => { this.load('history', 1); })
        Button($r('app.string.playlists')).layoutWeight(1).onClick(() => { this.load('playlists', 1); })
      }.width('100%')
      if (this.playlist) {
        Row({ space: 8 }) {
          Button($r('app.string.back')).onClick(() => { this.load('playlists', 1); })
          Text(this.playlist.name ?? '').layoutWeight(1).maxLines(1).fontColor('#14251F')
        }.width('100%')
      }
      Text(this.busy ? $r('app.string.loading') : (this.message || (this.section && !this.total ?
        $r('app.string.no_records') : '')))
        .fontColor(this.message ? '#A42121' : '#52665D')
      Scroll() {
        if (this.section === 'playlists' && !this.playlist) {
          Column({ space: 6 }) {
            ForEach(this.playlists, (item: SonicoreCollection) => {
              Button($r('app.string.playlist_count', item.name ?? '', item.track_count ?? 0)).width('100%')
                .fontColor('#14251F').backgroundColor('#FFFFFF')
                .onClick(() => { this.load('playlists', 1, item); })
            }, (item: SonicoreCollection): string => item.id)
          }.width('100%')
        } else {
          SonicoreTrackList({ serverAddress: this.serverAddress, tracks: this.tracks,
            onPlay: (id: string) => { this.onPlay(this.tracks, id); } })
        }
      }.width('100%').layoutWeight(1).align(Alignment.Top)
      if ((this.section !== 'playlists' || this.playlist) && this.total > 30) {
        Row({ space: 10 }) {
          Button($r('app.string.previous_page')).enabled(!this.busy && this.currentPage > 1)
            .onClick(() => { this.load(this.section, this.currentPage - 1, this.playlist); })
          Text(`${this.currentPage} / ${Math.ceil(this.total / 30)}`)
          Button($r('app.string.next_page')).enabled(!this.busy && this.currentPage * 30 < this.total)
            .onClick(() => { this.load(this.section, this.currentPage + 1, this.playlist); })
        }
      }
      if (this.confirming) {
        Text($r('app.string.sign_out_warning')).fontColor('#52665D')
      }
      Row({ space: 8 }) {
        if (!this.confirming) {
          Button($r('app.string.settings')).onClick(() => { this.settingsShown = true; })
        }
        Button(this.confirming ? $r('app.string.cancel') : $r('app.string.manage_servers')).onClick(() => {
          if (this.confirming) { this.confirming = false; } else { this.onManageServers(); }
        })
        Button(this.confirming ? $r('app.string.confirm_sign_out') : $r('app.string.sign_out'))
          .backgroundColor('#A42121').onClick(() => {
          if (this.confirming) { this.onSignOut(); } else { this.confirming = true; }
        })
      }
      }
    }.width('100%').height('100%').padding(18).alignItems(HorizontalAlign.Start)
  }
}

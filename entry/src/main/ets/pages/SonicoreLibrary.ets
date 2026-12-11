import { SonicoreClient, SonicoreSession, SonicoreTrack, SonicoreTrackPage } from '../server/SonicoreClient';
import { withSonicoreSession } from '../server/SonicoreSessions';
import { SonicoreCatalogSearch, SonicoreCollection, SonicoreCollectionPage } from '../server/SonicoreClient';
import { SonicoreArtwork, SonicoreTrackList } from './SonicoreTrackList';
import { sonicoreString } from '../SonicoreStrings';

@Component
export struct SonicoreLibrary {
  @Prop serverAddress: string = '';
  onPlay: (tracks: SonicoreTrack[], trackId: string) => void = () => {};
  onQueue: (track: SonicoreTrack) => boolean = () => false;
  @State private tracks: SonicoreTrack[] = [];
  @State private searchText: string = '';
  @State private appliedSearch: string = '';
  @State private currentPage: number = 1;
  @State private total: number = 0;
  @State private busy: boolean = false;
  @State private message: string = '';
  @State private tab: string = 'tracks';
  @State private collections: SonicoreCollection[] = [];
  @State private selected?: SonicoreCollection = undefined;
  @State private albumTable: boolean = false;
  @State private artistTable: boolean = false;
  private revision: number = 0;
  private searchTimer: number = -1;

  aboutToAppear(): void { this.load(1, ''); }
  aboutToDisappear(): void {
    this.cancelSearch();
    this.revision++;
  }

  private cancelSearch(): void {
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
  }

  private scheduleSearch(text: string): void {
    this.searchText = text;
    this.cancelSearch();
    this.revision++;
    this.busy = true;
    this.message = '';
    this.searchTimer = setTimeout(() => { this.load(1, this.searchText.trim()); }, 300);
  }

  private nextTracks(): void {
    if ((this.tab === 'tracks' || this.selected) && !this.busy && this.currentPage * 20 < this.total) {
      this.load(this.currentPage + 1, this.appliedSearch);
    }
  }

  private async load(page: number, search: string): Promise<void> {
    this.cancelSearch();
    const revision = ++this.revision;
    const tab = this.tab;
    const selected = this.selected;
    const trackView = tab === 'tracks' || !!selected;
    const append = trackView && page > 1;
    this.busy = true;
    this.message = '';
    if (!append) {
      this.tracks = [];
      this.collections = [];
      this.total = 0;
      this.currentPage = page;
    }
    this.appliedSearch = search;
    try {
      const paging = `page=${page}&per_page=${trackView ? 20 : 30}`;
      const query = encodeURIComponent(search);
      if (tab === 'tracks' || selected) {
        const result = await withSonicoreSession<SonicoreTrackPage>(this.serverAddress, (auth: SonicoreSession) =>
          selected ? SonicoreClient.collectionTracks(this.serverAddress, auth.token,
            `data/${tab}/${encodeURIComponent(selected.id)}?${paging}`) :
            SonicoreClient.listTracks(this.serverAddress, auth.token, `data/tracks?${paging}&q=${query}`));
        if (revision !== this.revision) { return; }
        this.tracks = append ? this.tracks.concat(result.items) : result.items;
        this.currentPage = page;
        this.total = result.total;
      } else {
        const result = await withSonicoreSession<SonicoreCollectionPage>(this.serverAddress,
          async (auth: SonicoreSession): Promise<SonicoreCollectionPage> => {
            if (!search) {
              return SonicoreClient.request<SonicoreCollectionPage>(this.serverAddress, auth.token,
                `data/${tab}?${paging}`);
            }
            const matches = await SonicoreClient.request<SonicoreCatalogSearch>(this.serverAddress, auth.token,
              `data/search?q=${query}`);
            const items = (tab === 'albums' ? matches.albums : matches.artists) ?? [];
             return { items: items.slice((page - 1) * 30, page * 30), total: items.length };
          });
        if (revision !== this.revision) { return; }
        this.collections = result.items ?? [];
        this.total = result.total;
      }
    } catch (error) {
      if (revision === this.revision) {
        this.message = error instanceof Error ? error.message : sonicoreString($r('app.string.err_library'));
      }
    } finally {
      if (revision === this.revision) { this.busy = false; }
    }
  }

  private switchTab(tab: string): void {
    this.tab = tab;
    this.selected = undefined;
    this.load(1, this.searchText.trim());
  }

  private tableMode(): boolean { return this.tab === 'albums' ? this.albumTable : this.artistTable; }

  private toggleCollectionLayout(): void {
    if (this.tab === 'albums') { this.albumTable = !this.albumTable; }
    else { this.artistTable = !this.artistTable; }
  }

  private collectionMetadata(item: SonicoreCollection): string {
    if (this.tab === 'albums') { return item.year ? `${item.year}` : ''; }
    return item.track_count === undefined ? '' : sonicoreString($r('app.string.track_count'), item.track_count);
  }

  @Builder
  private searchTab(label: Resource, tab: string) {
    Button({ type: ButtonType.Normal }) {
      Column() {
        Text(label).height(41).fontSize(15)
          .fontColor(this.tab === tab ? '#13654C' : '#52665D')
          .fontWeight(this.tab === tab ? FontWeight.Bold : FontWeight.Medium)
        Row().width('100%').height(3).backgroundColor(this.tab === tab ? '#16845F' : '#DCE8E1')
      }.width('100%').padding({ left: 18, right: 18 })
    }.layoutWeight(1).height(44).padding(0).borderRadius(0).backgroundColor(Color.Transparent)
      .accessibilitySelected(this.tab === tab).onClick(() => { this.switchTab(tab); })
  }

  build() {
    Column({ space: 12 }) {
      Row() {
        this.searchTab($r('app.string.songs'), 'tracks')
        this.searchTab($r('app.string.albums'), 'albums')
        this.searchTab($r('app.string.artists'), 'artists')
      }.width('100%').padding({ left: 18, right: 18 })
      if (this.selected) {
        Row({ space: 8 }) {
          Button($r('app.string.back')).onClick(() => { this.selected = undefined; this.load(1, this.appliedSearch); })
          Text(this.selected.title ?? this.selected.name ?? '').layoutWeight(1).maxLines(1)
        }.width('100%').padding({ left: 18, right: 18 })
      } else {
        Search({ value: this.searchText, placeholder: this.tab === 'tracks' ? $r('app.string.search_songs') :
          this.tab === 'albums' ? $r('app.string.search_albums') : $r('app.string.search_artists') })
          .width('calc(100% - 36vp)').height(44)
          .margin({ left: 18, right: 18 })
          .onChange((text: string) => { this.scheduleSearch(text); })
          .onSubmit((text: string) => { this.searchText = text; this.load(1, text.trim()); })
      }
      if (this.tab !== 'tracks' && !this.selected) {
        Row({ space: 8 }) {
          Text(this.busy ? $r('app.string.loading') : (this.message || (this.total ?
            $r('app.string.result_count', this.total) : $r('app.string.no_results'))))
            .layoutWeight(1).fontColor(this.message ? '#A42121' : '#52665D')
          Button(this.tableMode() ? $r('app.string.list_view') : $r('app.string.table_view')).height(36).fontSize(13)
            .fontColor('#13654C').backgroundColor('#E5EEE9').onClick(() => { this.toggleCollectionLayout(); })
        }.width('100%').padding({ left: 18, right: 18 })
      }
      Scroll() {
        if (this.tab === 'tracks' || this.selected) {
          SonicoreTrackList({ tracks: this.tracks, serverAddress: this.serverAddress,
             trackContext: this.selected ? this.tab : '', enableTrackMenu: true, onQueue: this.onQueue,
             onPlay: (id: string) => { this.onPlay(this.tracks, id); } })
             .padding({ left: 18, right: 18 })
         } else {
          Column({ space: 6 }) {
            if (this.tableMode() && this.collections.length > 0) {
              Row({ space: 8 }) {
                Text($r('app.string.name')).layoutWeight(2)
                if (this.tab === 'albums') { Text($r('app.string.artists')).layoutWeight(1); }
                Text(this.tab === 'albums' ? $r('app.string.year') : $r('app.string.songs')).width(58).textAlign(TextAlign.End)
              }.width('100%').padding(10).backgroundColor('#E5EEE9')
            }
            ForEach(this.collections, (item: SonicoreCollection) => {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 8 }) {
                  if (!this.tableMode()) {
                    SonicoreArtwork({ serverAddress: this.serverAddress, coverId: item.cover_image_id ?? '',
                      roundCover: this.tab === 'artists' })
                  }
                  Column({ space: 4 }) {
                    Text(item.title || item.name || '').fontSize(15).fontColor('#14251F').maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (!this.tableMode() && this.tab === 'albums' && item.artist?.name) {
                      Text(item.artist?.name ?? '').fontSize(13).fontColor('#52665D').maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }.layoutWeight(2).alignItems(HorizontalAlign.Start)
                  if (this.tableMode() && this.tab === 'albums') {
                    Text(item.artist?.name || '—').layoutWeight(1).fontSize(13).fontColor('#52665D').maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  Text(this.collectionMetadata(item) || (this.tableMode() ? '—' : ''))
                    .width(58).textAlign(TextAlign.End).fontSize(13).fontColor('#52665D')
                 }.width('100%')
              }.width('100%').padding(10).borderRadius(this.tableMode() ? 2 : 8).backgroundColor('#FFFFFF')
                .enabled(!this.busy).onClick(() => { this.selected = item; this.load(1, this.appliedSearch); })
            }, (item: SonicoreCollection): string => item.id)
           }.width('100%').padding({ left: 18, right: 18 })
        }
       }.align(Alignment.Top).width('100%').layoutWeight(1).scrollBar(BarState.Auto)
         .onReachEnd(() => { this.nextTracks(); })
       if ((this.tab === 'tracks' || this.selected) && (this.busy || this.message || !this.tracks.length)) {
         Text(this.busy ? $r('app.string.loading') : (this.message || $r('app.string.no_results')))
           .padding({ left: 18, right: 18 }).fontColor(this.message ? '#A42121' : '#52665D')
       }
       if (this.tab !== 'tracks' && !this.selected) {
        Row({ space: 12 }) {
        Button($r('app.string.previous_page')).enabled(!this.busy && this.currentPage > 1)
          .onClick(() => { this.load(this.currentPage - 1, this.appliedSearch); })
        Text(`${this.currentPage} / ${Math.max(1, Math.ceil(this.total / 30))}`).fontColor('#52665D')
        Button($r('app.string.next_page')).enabled(!this.busy && this.currentPage * 30 < this.total)
          .onClick(() => { this.load(this.currentPage + 1, this.appliedSearch); })
        }.width('100%').justifyContent(FlexAlign.Center)
       }
     }.width('100%').height('100%').padding({ top: 18, bottom: 18 }).alignItems(HorizontalAlign.Start)
  }
}

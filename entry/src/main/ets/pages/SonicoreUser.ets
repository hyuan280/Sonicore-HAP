import { image } from '@kit.ImageKit';
import { fileIo } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { sonicoreString } from '../SonicoreStrings';
import { SonicoreClient, SonicoreCollection, SonicoreProfile, SonicoreSession, SonicoreTrack,
  SonicoreTrackPage } from '../server/SonicoreClient';
import { sonicoreSessions, withSonicoreSession } from '../server/SonicoreSessions';
import { SonicoreTrackList } from './SonicoreTrackList';
import { SonicoreListSpinner } from './SonicoreListSpinner';

interface SonicorePlaylistList {
  items: SonicoreCollection[] | null;
}

const MINE_PAGE_SIZE: number = 20;
const PLAYLIST_SWIPE_THRESHOLD: number = 88;
const PLAYLIST_CARD_HEIGHT: number = 68;
const MINE_REFRESH_THRESHOLD: number = 64;

@Component
export struct SonicoreUser {
  @Prop serverAddress: string = '';
  @Prop scrollTail: number = 0;
  @Prop signingOut: boolean = false;
  onOpenSettings: () => void = () => {};
  onPlay: (tracks: SonicoreTrack[], trackId: string) => void = () => {};
  onQueue: (tracks: SonicoreTrack[]) => Promise<number> = async () => 0;
  onSignOut: () => void = () => {};
  registerBackHandler: (handler: () => boolean) => void = () => {};
  @State private activeSection: string = 'playlists';
  @State private profile?: SonicoreProfile = undefined;
  @State private profileBusy: boolean = false;
  @State private profileOffset: number = 0;
  @State private avatar?: image.PixelMap = undefined;
  @State private avatarPreviewShown: boolean = false;
  @State private avatarBusy: boolean = false;
  @State private avatarError: string = '';
  @State private avatarDraft?: image.PixelMap = undefined;
  @State private avatarDraftWidth: number = 1;
  @State private avatarDraftHeight: number = 1;
  @State private cropZoom: number = 1;
  @State private cropOffsetX: number = 0;
  @State private cropOffsetY: number = 0;
  @State private cropStageWidth: number = 0;
  @State private cropStageHeight: number = 0;
  @State private detailPlaylist?: SonicoreCollection = undefined;
  @State private playlistCounts: Map<string, number> = new Map<string, number>();
  @State private deletedPlaylistIds: string[] = [];
  @State private deletingPlaylist: boolean = false;
  private mineStack: NavPathStack = new NavPathStack();
  private profileRevision: number = 0;
  private cropPanX: number = 0;
  private cropPanY: number = 0;
  private cropPinching: boolean = false;
  private cropPinchScale: number = 1;
  private cropPinchX: number = 0;
  private cropPinchY: number = 0;
  private selectionBack: Map<string, () => boolean> = new Map<string, () => boolean>();

  aboutToAppear(): void {
    this.loadProfile();
    this.registerBackHandler((): boolean => {
      if (this.avatarPreviewShown) {
        if (!this.avatarBusy) { this.avatarPreviewShown = false; }
        return true;
      }
      if (this.mineStack.size() === 0) {
        const back = this.selectionBack.get(this.activeSection);
        return back ? back() : false;
      }
      return this.backFromPlaylist();
    });
  }

  private backFromPlaylist(): boolean {
    if (this.deletingPlaylist) { return true; }
    if (!(this.selectionBack.get('playlist-detail')?.() ?? false)) { this.mineStack.pop(); }
    return true;
  }

  aboutToDisappear(): void {
    this.profileRevision++;
    this.profileBusy = false;
    this.avatarPreviewShown = false;
    this.avatarBusy = false;
    this.avatar?.release();
    this.avatar = undefined;
    this.clearAvatarDraft();
    this.registerBackHandler((): boolean => false);
  }

  private async loadProfile(): Promise<void> {
    if (this.profileBusy || this.avatarBusy) { return; }
    const revision = ++this.profileRevision;
    const address = this.serverAddress;
    this.profileBusy = true;
    try {
      const profile = await withSonicoreSession<SonicoreProfile>(address,
        (auth: SonicoreSession) => SonicoreClient.getProfile(address, auth.token));
      if (revision !== this.profileRevision) { return; }
      this.profile = profile;
      if (!profile.avatar_format) {
        const previous = this.avatar;
        this.avatar = undefined;
        await previous?.release();
        return;
      }
      const bytes = await withSonicoreSession<ArrayBuffer | undefined>(address,
        (auth: SonicoreSession) => SonicoreClient.getAvatar(address, auth.token));
      if (!bytes?.byteLength || revision !== this.profileRevision) { return; }
      const avatar = await this.decodeAvatar(bytes);
      if (revision === this.profileRevision) {
        const previous = this.avatar;
        this.avatar = avatar;
        await previous?.release();
      } else {
        await avatar.release();
      }
    } catch (_) {
      if (revision === this.profileRevision) {
        this.getUIContext().getPromptAction().showToast({ message: $r('app.string.err_user') });
      }
    } finally {
      if (revision === this.profileRevision) { this.profileBusy = false; }
    }
  }

  private consumeProfileScroll(offset: number, position: number): number {
    const available = offset < 0 ? Math.min(0, offset + Math.max(0, position)) : offset;
    const next = Math.max(0, Math.min(48, this.profileOffset + available));
    const consumed = next - this.profileOffset;
    if (consumed !== 0) { this.profileOffset = next; }
    return offset - consumed;
  }

  private roleLabel(): ResourceStr {
    switch (this.profile?.role ?? sonicoreSessions.get(this.serverAddress)?.role) {
      case 'super_admin': return $r('app.string.mine_role_super_admin');
      case 'admin': return $r('app.string.mine_role_admin');
      case 'user': return $r('app.string.mine_role_user');
      default: return '';
    }
  }

  private async decodeAvatar(bytes: ArrayBuffer): Promise<image.PixelMap> {
    const source = image.createImageSource(bytes);
    try {
      return await source.createPixelMap();
    } finally {
      await source.release();
    }
  }

  private clearAvatarDraft(): void {
    this.avatarDraft?.release();
    this.avatarDraft = undefined;
    this.cropZoom = 1;
    this.cropOffsetX = 0;
    this.cropOffsetY = 0;
    this.cropPinching = false;
    this.avatarError = '';
  }

  private async pickAvatar(): Promise<void> {
    if (this.avatarBusy || this.profileBusy) { return; }
    const revision = this.profileRevision;
    this.avatarBusy = true;
    this.avatarError = '';
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const result = await new photoAccessHelper.PhotoViewPicker().select(options);
      const uri = result.photoUris[0];
      if (!uri || revision !== this.profileRevision || !this.avatarPreviewShown) { return; }
      const file: fileIo.File = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
      let draft: image.PixelMap;
      try {
        if (revision !== this.profileRevision || !this.avatarPreviewShown) { return; }
        const source = image.createImageSource(file.fd);
        try {
          const info = await source.getImageInfo();
          const scale = Math.min(1, 1536 / Math.max(info.size.width, info.size.height));
          draft = await source.createPixelMap({ editable: true, desiredSize: {
            width: Math.max(1, Math.round(info.size.width * scale)),
            height: Math.max(1, Math.round(info.size.height * scale))
          } });
        } finally {
          await source.release();
        }
      } finally {
        await fileIo.close(file);
      }
      if (revision !== this.profileRevision || !this.avatarPreviewShown) {
        await draft.release();
        return;
      }
      const size = draft.getImageInfoSync().size;
      this.clearAvatarDraft();
      this.avatarDraftWidth = size.width;
      this.avatarDraftHeight = size.height;
      this.avatarDraft = draft;
    } catch (error) {
      if (revision === this.profileRevision && this.avatarPreviewShown) {
        this.avatarError = error instanceof Error ? error.message : sonicoreString($r('app.string.mine_avatar_read'));
      }
    } finally {
      if (revision === this.profileRevision) { this.avatarBusy = false; }
    }
  }

  private cropPixelsToVp(zoom: number): number {
    return Math.min(this.cropStageWidth / this.avatarDraftWidth,
      this.cropStageHeight / this.avatarDraftHeight) * zoom;
  }

  private cropSideVp(): number {
    return Math.min(this.avatarDraftWidth, this.avatarDraftHeight) * this.cropPixelsToVp(1);
  }

  private cropWidth(): number {
    return Math.max(1, Math.round(Math.min(this.avatarDraftWidth, this.avatarDraftHeight) / this.cropZoom));
  }

  private resizeAvatarCrop(area: Area): void {
    const previous = this.cropPixelsToVp(1);
    this.cropStageWidth = Number(area.width);
    this.cropStageHeight = Number(area.height);
    const ratio = previous > 0 ? this.cropPixelsToVp(1) / previous : 1;
    this.moveAvatarCrop(this.cropZoom, this.cropOffsetX * ratio, this.cropOffsetY * ratio);
  }

  private moveAvatarCrop(zoom: number, x: number, y: number): void {
    const pixelsToVp = this.cropPixelsToVp(zoom);
    const maxX = Math.max(0, (this.avatarDraftWidth * pixelsToVp - this.cropSideVp()) / 2);
    const maxY = Math.max(0, (this.avatarDraftHeight * pixelsToVp - this.cropSideVp()) / 2);
    this.cropZoom = zoom;
    this.cropOffsetX = Math.max(-maxX, Math.min(maxX, x));
    this.cropOffsetY = Math.max(-maxY, Math.min(maxY, y));
  }

  private panAvatarCrop(event: GestureEvent): void {
    const dx = event.offsetX - this.cropPanX;
    const dy = event.offsetY - this.cropPanY;
    this.cropPanX = event.offsetX;
    this.cropPanY = event.offsetY;
    if (!this.avatarBusy && !this.cropPinching) {
      this.moveAvatarCrop(this.cropZoom, this.cropOffsetX + dx, this.cropOffsetY + dy);
    }
  }

  private pinchAvatarCrop(event: GestureEvent): void {
    if (this.avatarBusy || !this.cropPinching || !(event.scale > 0)) { return; }
    const maxZoom = Math.min(4, this.avatarDraftWidth, this.avatarDraftHeight);
    const zoom = Math.max(1, Math.min(maxZoom, this.cropZoom * event.scale / this.cropPinchScale));
    const ratio = zoom / this.cropZoom;
    const x = event.pinchCenterX - this.cropStageWidth / 2;
    const y = event.pinchCenterY - this.cropStageHeight / 2;
    this.moveAvatarCrop(zoom, x + (this.cropOffsetX - this.cropPinchX) * ratio,
      y + (this.cropOffsetY - this.cropPinchY) * ratio);
    this.cropPinchScale = event.scale;
    this.cropPinchX = x;
    this.cropPinchY = y;
  }

  private avatarCropOrigin(dimension: number, offsetVp: number, side: number): number {
    const pixelsToVp = this.cropPixelsToVp(this.cropZoom);
    const origin = Math.round((dimension - side) / 2 - offsetVp / pixelsToVp);
    return Math.max(0, Math.min(dimension - side, origin));
  }

  private async saveAvatar(): Promise<void> {
    const draft = this.avatarDraft;
    if (this.avatarBusy || this.profileBusy || !draft || this.cropSideVp() <= 0) { return; }
    const revision = this.profileRevision;
    const address = this.serverAddress;
    this.avatarBusy = true;
    this.avatarError = '';
    let cropped: image.PixelMap | undefined;
    try {
      const side = this.cropWidth();
      const x = this.avatarCropOrigin(this.avatarDraftWidth, this.cropOffsetX, side);
      const y = this.avatarCropOrigin(this.avatarDraftHeight, this.cropOffsetY, side);
      cropped = await draft.clone();
      if (side !== this.avatarDraftWidth || side !== this.avatarDraftHeight) {
        await cropped.crop({ x, y, size: { width: side, height: side } });
      }
      if (side > 512) { await cropped.scale(512 / side, 512 / side); }
      const packer = image.createImagePacker();
      let bytes: ArrayBuffer;
      try {
        bytes = await packer.packToData(cropped, { format: 'image/jpeg', quality: 90 });
      } finally {
        await packer.release();
      }
      if (revision !== this.profileRevision) { return; }
      await withSonicoreSession<void>(address,
        (auth: SonicoreSession) => SonicoreClient.uploadAvatar(address, auth.token, bytes));
      if (revision !== this.profileRevision) { return; }
      this.avatar?.release();
      this.avatar = cropped;
      cropped = undefined;
      this.clearAvatarDraft();
      this.avatarPreviewShown = false;
    } catch (error) {
      if (revision === this.profileRevision) {
        this.avatarError = error instanceof Error ? error.message : sonicoreString($r('app.string.err_user'));
      }
    } finally {
      await cropped?.release();
      if (revision === this.profileRevision) { this.avatarBusy = false; }
    }
  }

  @Builder
  private avatarPreview() {
    Column({ space: 12 }) {
      Row() {
        Text($r('app.string.mine_avatar_edit')).layoutWeight(1).fontSize(20)
          .fontWeight(FontWeight.Bold).fontColor('#14251F')
        Button() {
          Image($r('app.media.selection_close')).width(24).height(24).draggable(false)
        }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText($r('app.string.close')).enabled(!this.avatarBusy)
          .onClick(() => { this.avatarPreviewShown = false; })
      }.width('100%')
      if (this.avatarDraft) {
        Stack({ alignContent: Alignment.Center }) {
          if (this.cropSideVp() > 0) {
            Stack({ alignContent: Alignment.Center }) {
              Image(this.avatarDraft)
                .width(this.avatarDraftWidth * this.cropPixelsToVp(1))
                .height(this.avatarDraftHeight * this.cropPixelsToVp(1))
                .objectFit(ImageFit.Contain).draggable(false)
                .scale({ x: this.cropZoom, y: this.cropZoom })
            }.width('100%').height('100%').translate({ x: this.cropOffsetX, y: this.cropOffsetY })
              .hitTestBehavior(HitTestMode.None)
            Column() {
              Row().width('100%').layoutWeight(1).backdropBlur(12).backgroundColor('#66FFFFFF')
              Row() {
                Column().height('100%').layoutWeight(1).backdropBlur(12).backgroundColor('#66FFFFFF')
                Stack().width(this.cropSideVp()).height('100%').border({ width: 1, color: Color.White })
                Column().height('100%').layoutWeight(1).backdropBlur(12).backgroundColor('#66FFFFFF')
              }.width('100%').height(this.cropSideVp())
              Row().width('100%').layoutWeight(1).backdropBlur(12).backgroundColor('#66FFFFFF')
            }.width('100%').height('100%').hitTestBehavior(HitTestMode.None)
          }
        }.width('100%').layoutWeight(1).clip(true).backgroundColor(Color.White)
        .onAreaChange((_oldArea: Area, newArea: Area) => { this.resizeAvatarCrop(newArea); })
        .priorityGesture(GestureGroup(GestureMode.Parallel,
          PanGesture({ fingers: 1, isFingerCountLimited: true })
            .onActionStart((event: GestureEvent) => {
              this.cropPanX = event.offsetX;
              this.cropPanY = event.offsetY;
            })
            .onActionUpdate((event: GestureEvent) => { this.panAvatarCrop(event); }),
          PinchGesture({ fingers: 2 })
            .onActionStart((event: GestureEvent) => {
              this.cropPinching = true;
              this.cropPinchScale = event.scale > 0 ? event.scale : 1;
              this.cropPinchX = event.pinchCenterX - this.cropStageWidth / 2;
              this.cropPinchY = event.pinchCenterY - this.cropStageHeight / 2;
            })
            .onActionUpdate((event: GestureEvent) => { this.pinchAvatarCrop(event); })
            .onActionEnd(() => { this.cropPinching = false; })
            .onActionCancel(() => { this.cropPinching = false; })
        ))
        Text($r('app.string.mine_avatar_crop_width', this.cropWidth())).fontColor('#52665D')
      } else if (this.avatar) {
        Image(this.avatar).width(180).height(180).objectFit(ImageFit.Contain).draggable(false)
      } else {
        Image($r('app.media.nav_user')).width(128).height(128).padding(32).borderRadius(64)
          .backgroundColor('#D1E8DD').draggable(false)
      }
      if (this.avatarError) { Text(this.avatarError).fontColor('#A42121') }
      if (this.avatarBusy) { Text($r('app.string.loading')).fontColor('#52665D') }
      Row({ space: 8 }) {
        Button($r('app.string.mine_avatar_choose')).enabled(!this.avatarBusy && !this.profileBusy)
          .onClick(() => { this.pickAvatar(); })
        Button($r('app.string.mine_avatar_upload'))
          .enabled(!this.avatarBusy && !this.profileBusy && this.avatarDraft !== undefined && this.cropSideVp() > 0)
          .onClick(() => { this.saveAvatar(); })
      }
    }.width('100%').height('100%').padding(18)
  }

  private confirmSignOut(): void {
    this.getUIContext().showAlertDialog({
      title: $r('app.string.mine_sign_out_title'),
      message: $r('app.string.sign_out_warning'),
      primaryButton: { value: $r('app.string.cancel'), action: () => {} },
      secondaryButton: { value: $r('app.string.confirm_sign_out'), action: () => { this.onSignOut(); } }
    });
  }

  private confirmDeletePlaylist(item?: SonicoreCollection, fromDetail: boolean = false): void {
    if (!item || this.deletingPlaylist) { return; }
    this.getUIContext().showAlertDialog({
      title: $r('app.string.delete_playlist'),
      message: $r('app.string.confirm_delete_playlist', item.name ?? item.id),
      primaryButton: { value: $r('app.string.cancel'), action: () => {} },
      secondaryButton: { value: $r('app.string.delete_playlist'),
        action: () => { this.deletePlaylist(item.id, fromDetail); } }
    });
  }

  private async deletePlaylist(id: string, fromDetail: boolean): Promise<void> {
    if (this.deletingPlaylist) { return; }
    const address = this.serverAddress;
    this.deletingPlaylist = true;
    try {
      await withSonicoreSession<void>(address, (auth: SonicoreSession) =>
        SonicoreClient.deletePlaylist(address, auth.token, id));
      if (address !== this.serverAddress) { return; }
      this.deletedPlaylistIds = this.deletedPlaylistIds.concat(id);
      const counts = new Map<string, number>(this.playlistCounts);
      counts.delete(id);
      this.playlistCounts = counts;
      if (fromDetail && this.mineStack.size() > 0 && this.detailPlaylist?.id === id) {
        this.mineStack.pop();
        this.detailPlaylist = undefined;
      }
    } catch (_) {
      this.getUIContext().getPromptAction().showToast({ message: $r('app.string.err_delete_playlist') });
    } finally {
      this.deletingPlaylist = false;
    }
  }

  @Builder
  private mineDestination(name: string) {
    if (name === 'playlist-detail') {
      NavDestination() {
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            Button() {
              Image($r('app.media.mine_back')).width(24).height(24).draggable(false)
            }.width(40).height(40).padding(0).backgroundColor(Color.Transparent)
              .accessibilityText($r('app.string.back')).onClick(() => { this.backFromPlaylist(); })
            Row({ space: 8 }) {
              Text(this.detailPlaylist?.name ?? '').maxLines(1).fontSize(16).fontColor('#14251F')
                .textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
               Text($r('app.string.mine_track_count', this.playlistCounts.get(this.detailPlaylist?.id ?? '') ??
                 this.detailPlaylist?.track_count ?? 0))
                .fontSize(12).fontColor('#52665D').maxLines(1).flexShrink(0)
            }.layoutWeight(1)
            Button() {
              Image($r('app.media.menu_delete')).width(22).height(22).draggable(false)
            }.width(40).height(40).padding(0).backgroundColor(Color.Transparent)
              .accessibilityText($r('app.string.delete_playlist'))
              .enabled(!this.deletingPlaylist && this.detailPlaylist !== undefined)
              .onClick(() => { this.confirmDeletePlaylist(this.detailPlaylist, true); })
          }.width('100%').padding({ left: 18, right: 18 })
          if (this.detailPlaylist) {
            this.sectionContent('playlist-detail', this.detailPlaylist)
          }
        }.width('100%').height('100%').padding({ top: 18 })
      }.hideTitleBar(true).onBackPressed((): boolean => this.backFromPlaylist())
    }
  }

  @Builder
  private sectionContent(section: string, playlist?: SonicoreCollection) {
    SonicoreMineSection({
      serverAddress: this.serverAddress,
      scrollTail: this.scrollTail,
      section: section,
      playlist: playlist,
      playlistCounts: this.playlistCounts,
      deletedPlaylistIds: this.deletedPlaylistIds,
      deletingPlaylist: this.deletingPlaylist,
      onDeletePlaylist: (item: SonicoreCollection) => { this.confirmDeletePlaylist(item); },
      onPlaylistCount: (id: string, count: number) => {
        if (this.playlistCounts.get(id) === count) { return; }
        const counts = new Map<string, number>(this.playlistCounts);
        counts.set(id, count);
        this.playlistCounts = counts;
      },
      onPlay: (tracks: SonicoreTrack[], id: string) => { this.onPlay(tracks, id); },
      onQueue: this.onQueue,
      consumeListScroll: (offset: number, position: number): number =>
        section === 'playlist-detail' ? offset : this.consumeProfileScroll(offset, position),
      registerSelectionBack: (handler: (() => boolean) | undefined) => {
        if (handler) { this.selectionBack.set(section, handler); }
        else { this.selectionBack.delete(section); }
      },
      onOpenPlaylist: (item: SonicoreCollection) => {
        this.detailPlaylist = item;
        this.mineStack.pushPath({ name: 'playlist-detail' });
      }
    }).layoutWeight(1)
  }

  @Builder
  private sectionTab(label: Resource, section: string) {
    Button({ type: ButtonType.Normal }) {
      Column() {
        Text(label).height(26).fontSize(15).margin({ bottom: 3 })
          .fontColor(this.activeSection === section ? '#13654C' : '#52665D')
          .fontWeight(this.activeSection === section ? FontWeight.Bold : FontWeight.Medium)
        Row().width('100%').height(3).backgroundColor('#16845F')
          .visibility(this.activeSection === section ? Visibility.Visible : Visibility.Hidden)
      }.width('100%').padding({ left: 18, right: 18 })
    }.layoutWeight(1).height(32).padding(0).borderRadius(0).backgroundColor(Color.Transparent)
      .accessibilitySelected(this.activeSection === section).onClick(() => { this.activeSection = section; })
  }

  build() {
    Navigation(this.mineStack) {
      Column() {
        Row() {
          Button() {
            Image($r('app.media.library_menu')).width(24).height(24).draggable(false)
          }.width(40).height(32).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText($r('app.string.settings')).onClick(() => { this.onOpenSettings(); })
          Text(this.serverAddress).layoutWeight(1).fontSize(14).fontColor('#52665D')
            .textAlign(TextAlign.Center).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Button() {
            Image($r('app.media.mine_logout')).width(24).height(24).draggable(false)
          }.width(40).height(32).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText($r('app.string.sign_out')).enabled(!this.signingOut)
            .onClick(() => { this.confirmSignOut(); })
        }.width('100%').padding({ left: 18, right: 18 }).margin({ bottom: 12 })
        Row({ space: 14 }) {
          Button() {
            if (this.avatar) {
              Image(this.avatar).width('100%').height('100%').objectFit(ImageFit.Cover).draggable(false)
            } else {
              Image($r('app.media.nav_user')).width('50%').height('50%').draggable(false)
            }
          }.width(64 - this.profileOffset / 2).height(64 - this.profileOffset / 2)
            .padding(0).borderRadius(32).clip(true).backgroundColor('#D1E8DD')
            .accessibilityText($r('app.string.mine_avatar_preview')).onClick(() => { this.avatarPreviewShown = true; })
            .bindSheet($$this.avatarPreviewShown, this.avatarPreview(), {
              height: '70%', preferType: SheetType.BOTTOM, showClose: false, dragBar: false,
              onWillDismiss: (action: DismissSheetAction) => { if (!this.avatarBusy) { action.dismiss(); } },
              onDisappear: () => { this.clearAvatarDraft(); }
            })
          Column({ space: 4 }) {
            Text(this.profile?.username ?? sonicoreSessions.get(this.serverAddress)?.username ?? '')
              .width('100%').fontSize(21 - this.profileOffset / 12).fontWeight(FontWeight.Bold).fontColor('#14251F')
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Column({ space: 4 }) {
              Text(this.profile?.email || '-').width('100%').fontSize(14).fontColor('#52665D')
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.roleLabel()).fontSize(13).fontWeight(FontWeight.Medium).fontColor('#13654C')
            }.width('100%').alignItems(HorizontalAlign.Start).height(Math.max(0, 38 - this.profileOffset))
              .opacity(Math.max(0, 1 - this.profileOffset / 38)).clip(true)
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Button() {
            Image($r('app.media.player_queue_refresh')).width(22).height(22).draggable(false)
          }.width(40).height(40).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText($r('app.string.mine_refresh_profile'))
            .enabled(!this.profileBusy && !this.avatarBusy && !this.signingOut)
            .opacity(this.profileBusy ? 0.5 : 1).onClick(() => { this.loadProfile(); })
        }.width('calc(100% - 36vp)').height(104 - this.profileOffset)
          .padding({ left: 12, right: 8 }).borderRadius(16).backgroundColor('#FFFFFF').clip(true)
          .margin({ bottom: 12 })
        Row() {
          this.sectionTab($r('app.string.mine_playlists'), 'playlists')
          this.sectionTab($r('app.string.mine_favorites'), 'favorites')
          this.sectionTab($r('app.string.mine_history'), 'history')
        }.width('100%').padding({ left: 18, right: 18 })
        if (this.activeSection === 'playlists') {
          this.sectionContent('playlists')
        } else if (this.activeSection === 'favorites') {
          this.sectionContent('favorites')
        } else {
          this.sectionContent('history')
        }
      }.width('100%').height('100%').padding({ top: 10 })
    }.mode(NavigationMode.Stack).hideTitleBar(true).navDestination(this.mineDestination)
      .width('100%').height('100%')
  }
}

@Component
struct SonicoreMineSection {
  @Prop serverAddress: string = '';
  @Prop scrollTail: number = 0;
  section: string = '';
  playlist?: SonicoreCollection = undefined;
  @Prop playlistCounts: Map<string, number> = new Map<string, number>();
  @Prop @Watch('removeDeletedPlaylists') deletedPlaylistIds: string[] = [];
  @Prop deletingPlaylist: boolean = false;
  onDeletePlaylist: (item: SonicoreCollection) => void = () => {};
  onPlaylistCount: (id: string, count: number) => void = () => {};
  onPlay: (tracks: SonicoreTrack[], trackId: string) => void = () => {};
  onQueue: (tracks: SonicoreTrack[]) => Promise<number> = async () => 0;
  consumeListScroll: (offset: number, position: number) => number = (offset: number) => offset;
  registerSelectionBack: (handler: (() => boolean) | undefined) => void = () => {};
  onOpenPlaylist: (item: SonicoreCollection) => void = () => {};
  @State private tracks: SonicoreTrack[] = [];
  @State private busy: boolean = false;
  @State private refreshing: boolean = false;
  @State private refreshPull: number = 0;
  @State private message: string = '';
  @State private playlists: SonicoreCollection[] = [];
  @State private playlistMenuId: string = '';
  @State private swipePlaylistId: string = '';
  @State private swipeOffset: number = 0;
  @State private playlistRemovalWidth: number = 88;
  private allPlaylists: SonicoreCollection[] = [];
  private nextPage: number = 1;
  private hasMore: boolean = true;
  private revision: number = 0;
  private mineScroller: Scroller = new Scroller();
  private refreshTouchActive: boolean = false;

  aboutToAppear(): void { this.loadNext(); }
  aboutToDisappear(): void {
    this.revision++;
    this.resetRefreshPull();
  }

  private resetRefreshPull(): void {
    this.refreshTouchActive = false;
    this.refreshPull = 0;
  }

  private handleRefreshTouch(event: TouchEvent): void {
    if (event.type === TouchType.Down) {
      this.resetRefreshPull();
      this.refreshTouchActive = event.touches.length === 1 && !this.refreshing;
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      const shouldRefresh = event.type === TouchType.Up && this.refreshTouchActive && !this.refreshing &&
        this.refreshPull >= MINE_REFRESH_THRESHOLD;
      this.refreshTouchActive = false;
      this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
        this.refreshPull = 0;
      });
      if (shouldRefresh) { this.loadNext(true); }
    }
  }

  private consumeRefreshScroll(offset: number, position: number): number {
    if (!this.refreshTouchActive || this.refreshing) { return this.consumeListScroll(offset, position); }
    const retracted = Math.min(this.refreshPull, Math.max(0, offset));
    if (retracted > 0) { this.refreshPull -= retracted; }
    const remaining = this.consumeListScroll(offset - retracted, position);
    const pull = Math.max(0, -remaining - Math.max(0, position));
    if (pull > 0) {
      this.refreshPull = Math.min(2 * MINE_REFRESH_THRESHOLD, this.refreshPull + pull);
    }
    return remaining + pull;
  }

  private async loadNext(refresh: boolean = false): Promise<void> {
    if (!refresh && (this.busy || this.refreshing || !this.hasMore)) { return; }
    if (refresh) {
      this.revision++;
      this.refreshing = true;
      this.nextPage = 1;
      this.hasMore = true;
      this.tracks = [];
      this.playlists = [];
      this.allPlaylists = [];
      this.resetPlaylistSwipe();
      this.playlistMenuId = '';
    }
    const revision = this.revision;
    const page = this.nextPage;
    const section = this.section;
    const playlist = this.playlist;
    this.busy = true;
    this.message = '';
    try {
      if (section === 'playlists') {
        if (page === 1) {
          const result = await withSonicoreSession<SonicorePlaylistList>(this.serverAddress,
            (auth: SonicoreSession) =>
              SonicoreClient.request<SonicorePlaylistList>(this.serverAddress, auth.token, 'user/playlists'));
          if (revision !== this.revision) { return; }
          this.allPlaylists = (result.items ?? []).filter((item: SonicoreCollection): boolean =>
            !this.deletedPlaylistIds.includes(item.id));
        }
        this.playlists = this.playlists.concat(this.allPlaylists.slice(this.playlists.length,
          this.playlists.length + MINE_PAGE_SIZE));
        this.hasMore = this.playlists.length < this.allPlaylists.length;
      } else {
        const paging = `page=${page}&per_page=${MINE_PAGE_SIZE}`;
        const filter = section === 'favorites' ? 'type=track' : 'sort=recent';
        const result = await withSonicoreSession<SonicoreTrackPage>(this.serverAddress, (auth: SonicoreSession) =>
          playlist ? SonicoreClient.collectionTracks(this.serverAddress, auth.token,
            `user/playlists/${encodeURIComponent(playlist.id)}?${paging}`) :
            SonicoreClient.listTracks(this.serverAddress, auth.token, `user/${section}/list?${filter}&${paging}`));
         if (revision !== this.revision) { return; }
         if (playlist) { this.onPlaylistCount(playlist.id, result.total); }
         const loaded = new Set<string>(this.tracks.map<string>((track: SonicoreTrack): string => this.rowId(track)));
         this.tracks = this.tracks.concat(result.items.filter((track: SonicoreTrack): boolean => {
           const id = this.rowId(track);
           if (loaded.has(id)) { return false; }
           loaded.add(id);
           return true;
         }));
        this.hasMore = page * MINE_PAGE_SIZE < result.total;
      }
      this.nextPage++;
    } catch (error) {
      if (revision === this.revision) {
        this.message = error instanceof Error ? error.message : sonicoreString($r('app.string.err_user'));
      }
    } finally {
      if (revision === this.revision) {
        this.busy = false;
        this.refreshing = false;
      }
    }
  }

  private removeDeletedPlaylists(): void {
    if (this.section !== 'playlists' || this.nextPage === 1) { return; }
    this.allPlaylists = this.allPlaylists.filter((item: SonicoreCollection): boolean =>
      !this.deletedPlaylistIds.includes(item.id));
    this.playlists = this.playlists.filter((item: SonicoreCollection): boolean =>
      !this.deletedPlaylistIds.includes(item.id));
    this.hasMore = this.playlists.length < this.allPlaylists.length;
  }

  private resetPlaylistSwipe(): void {
    this.swipePlaylistId = '';
    this.swipeOffset = 0;
  }

  private movePlaylistSwipe(id: string, offset: number): void {
    if (this.swipePlaylistId !== id || this.deletingPlaylist) { return; }
    if (offset <= -PLAYLIST_SWIPE_THRESHOLD) {
      this.resetPlaylistSwipe();
      this.playlistMenuId = id;
    } else {
      this.swipeOffset = Math.min(this.playlistRemovalWidth, offset);
    }
  }

  @Builder
  private playlistMenu(item: SonicoreCollection) {
    Menu() {
      MenuItem({ content: $r('app.string.delete_playlist'), startIcon: $r('app.media.menu_delete') })
        .onClick(() => {
          this.playlistMenuId = '';
          this.onDeletePlaylist(item);
        })
    }
  }

  @Builder
  private playlistCard(item: SonicoreCollection) {
    Stack() {
      if (this.swipePlaylistId === item.id && this.swipeOffset > 0) {
        Text($r('app.string.delete_playlist'))
          .width(this.playlistRemovalWidth).height(PLAYLIST_CARD_HEIGHT).position({ x: 0, y: 0 })
          .fontSize(13).fontColor(Color.White).textAlign(TextAlign.Center)
          .backgroundColor('#A42121').hitTestBehavior(HitTestMode.None)
      }
      Button({ type: ButtonType.Normal }) {
        Row({ space: 12 }) {
          Image($r('app.media.playlist_music')).width(24).height(24).draggable(false)
          Column({ space: 3 }) {
            Text(item.name ?? '').width('100%').fontSize(16).fontWeight(FontWeight.Medium).fontColor('#14251F')
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text($r('app.string.mine_track_count', this.playlistCounts.get(item.id) ?? item.track_count ?? 0))
              .fontSize(13).fontColor('#52665D')
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%').padding(12)
      }.width('100%').height(PLAYLIST_CARD_HEIGHT).padding(0).borderRadius(14).backgroundColor('#FFFFFF')
        .translate({ x: this.swipePlaylistId === item.id ? this.swipeOffset : 0 })
        .enabled(!this.deletingPlaylist).onClick(() => {
          if (!this.swipePlaylistId && !this.playlistMenuId) { this.onOpenPlaylist(item); }
        })
        .bindMenu(this.playlistMenuId === item.id, this.playlistMenu(item), {
          onDisappear: () => { if (this.playlistMenuId === item.id) { this.playlistMenuId = ''; } }
        })
    }.width('100%').borderRadius(14).clip(true)
      .priorityGesture(GestureGroup(GestureMode.Exclusive,
        PanGesture({ fingers: 1, direction: PanDirection.Horizontal })
          .onActionStart((event: GestureEvent) => {
            if (this.deletingPlaylist || this.playlistMenuId) { return; }
             this.swipePlaylistId = item.id;
             const ui = this.getUIContext();
             this.playlistRemovalWidth = Math.ceil(ui.px2vp(ui.getMeasureUtils().measureText({
               textContent: sonicoreString($r('app.string.delete_playlist')), fontSize: 13
             }))) + 4;
            this.movePlaylistSwipe(item.id, event.offsetX);
          })
          .onActionUpdate((event: GestureEvent) => { this.movePlaylistSwipe(item.id, event.offsetX); })
          .onActionEnd((event: GestureEvent) => {
            if (this.swipePlaylistId !== item.id) { return; }
            this.resetPlaylistSwipe();
            if (this.deletingPlaylist) { return; }
             if (event.offsetX >= this.playlistRemovalWidth) { this.onDeletePlaylist(item); }
            else if (event.offsetX <= -PLAYLIST_SWIPE_THRESHOLD) { this.playlistMenuId = item.id; }
          })
          .onActionCancel(() => { if (this.swipePlaylistId === item.id) { this.resetPlaylistSwipe(); } }),
        LongPressGesture({ duration: 300, repeat: false }).onAction(() => {
          if (!this.deletingPlaylist) { this.playlistMenuId = item.id; }
        })
      ))
  }

  @Builder
  private listStatus() {
    if (this.busy && !this.refreshing) {
      Row() {
        SonicoreListSpinner()
      }.width('100%').justifyContent(FlexAlign.Center)
    } else if (this.message) {
      Text(this.message).fontColor('#A42121')
      Button($r('app.string.retry')).onClick(() => { this.loadNext(); })
    } else if (!this.hasMore && !this.playlists.length && !this.tracks.length) {
      Text($r('app.string.no_records')).fontColor('#52665D')
    }
  }

  private loadAtEnd(): void {
    if (!this.message) { this.loadNext(); }
  }

  private rowId(track: SonicoreTrack): string {
    return this.section === 'history' ? (track.historyId ?? '') : track.id;
  }

  private removeRows(ids: string[]): void {
    const previousCount = this.tracks.length;
    this.tracks = this.tracks.filter((track: SonicoreTrack): boolean => !ids.includes(this.rowId(track)));
    const playlist = this.playlist;
    if (playlist) {
      const total = this.playlistCounts.get(playlist.id) ?? playlist.track_count ?? previousCount;
      this.onPlaylistCount(playlist.id, Math.max(0, total - (previousCount - this.tracks.length)));
    }
    if (!this.hasMore) { return; }
    if (this.refreshing) {
      this.loadNext(true);
      return;
    }
    this.revision++;
    this.busy = false;
    this.nextPage = Math.floor(this.tracks.length / MINE_PAGE_SIZE) + 1;
    this.loadNext();
  }

  @Builder
  private sectionList() {
      if (this.section !== 'playlists') {
        SonicoreTrackList({ serverAddress: this.serverAddress, tracks: this.tracks, scrollTail: this.scrollTail,
           removalContext: this.section, removalPlaylistId: this.playlist?.id ?? '',
           onRowsRemoved: (ids: string[]) => { this.removeRows(ids); },
          scrollController: this.mineScroller, enableTrackMenu: true, allowHeaderOverscroll: true,
          consumeListScroll: this.consumeListScroll,
          consumeDragScroll: this.section === 'playlist-detail' ? undefined :
            (offset: number, position: number): number => this.consumeRefreshScroll(offset, position),
          registerSelectionBack: this.registerSelectionBack,
          listFooter: () => { this.listStatus() },
          onListEnd: () => { this.loadAtEnd(); }, fillListViewport: true,
          onQueue: this.onQueue, onPlay: (id: string) => { this.onPlay(this.tracks, id); } }).layoutWeight(1)
      } else {
        Scroll(this.mineScroller) {
          Column({ space: 8 }) {
              ForEach(this.playlists, (item: SonicoreCollection) => {
                this.playlistCard(item)
              }, (item: SonicoreCollection): string => item.id)
            this.listStatus()
          }.width('100%').padding({ left: 18, right: 18, bottom: this.scrollTail }).alignItems(HorizontalAlign.Start)
            .onSizeChange(() => {
              if (this.mineScroller.isAtEnd()) { this.loadAtEnd(); }
            })
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
          .onReachEnd(() => { this.loadAtEnd(); })
          .onWillScroll((x: number, y: number, _state: ScrollState, source: ScrollSource): OffsetResult => {
            if (source !== ScrollSource.DRAG && source !== ScrollSource.FLING) { return { xOffset: x, yOffset: y }; }
            const position = this.mineScroller.currentOffset().yOffset;
            return { xOffset: x, yOffset: source === ScrollSource.DRAG ?
              this.consumeRefreshScroll(y, position) : this.consumeListScroll(y, position) };
          })
      }
  }

  private refreshRevealHeight(): number {
    return this.refreshing ? 48 : 48 * Math.min(1.5, this.refreshPull / MINE_REFRESH_THRESHOLD);
  }

  build() {
    Column() {
      if (this.section === 'playlist-detail') {
        this.sectionList()
      } else {
        Stack({ alignContent: Alignment.Top }) {
          Column() {
             SonicoreListSpinner()
           }.width('100%').height(this.refreshRevealHeight()).padding({ top: 10 })
             .clip(true).hitTestBehavior(HitTestMode.None)
          Column() {
            this.sectionList()
          }.width('100%').height('100%').translate({ y: this.refreshRevealHeight() })
        }.width('100%').layoutWeight(1).clip(true)
          .onTouch((event: TouchEvent) => { this.handleRefreshTouch(event); })
      }
    }.width('100%')
  }
}

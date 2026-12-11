import { SonicoreTrack } from '../server/SonicoreClient';
import { signOut } from '../server/SonicoreSessions';
import { SonicoreLibrary } from './SonicoreLibrary';
import { SonicorePlayer } from './SonicorePlayer';
import { SonicoreUser } from './SonicoreUser';
import { sonicoreString } from '../SonicoreStrings';

@Builder
export function SonicoreSongsBuilder() {
  SonicoreSongs()
}

@Component
struct SonicoreSongs {
  @State private serverAddress: string = '';
  @State private selectedTab: number = 0;
  @State private queue: SonicoreTrack[] = [];
  @State private playRequest: string = '';
  @State private playRevision: number = 0;
  @State private signingOut: boolean = false;
  @State private signOutError: string = '';
  private homeStack: NavPathStack = new NavPathStack();
  private homeDisposed: boolean = false;

  aboutToDisappear(): void {
    this.homeDisposed = true;
  }

  private play(tracks: SonicoreTrack[], trackId: string): void {
    this.queue = tracks;
    this.playRequest = trackId;
    this.playRevision++;
    this.selectedTab = 1;
  }

  private appendTrack(track: SonicoreTrack): boolean {
    if (this.queue.some((item: SonicoreTrack): boolean => item.id === track.id)) { return false; }
    this.queue = this.queue.concat([track]);
    return true;
  }

  private async exitAccount(): Promise<void> {
    const context = this.getUIContext().getHostContext();
    if (!context || this.signingOut) {
      return;
    }
    this.signingOut = true;
    this.signOutError = '';
    try {
      await signOut(this.serverAddress);
      const paths: string[] = this.homeStack.getAllPathName();
      if (!this.homeDisposed && paths.length > 0 && paths[paths.length - 1] === 'SonicoreSongs') {
        this.homeStack.pop();
      }
    } catch (_) {
      this.signOutError = sonicoreString($r('app.string.err_sign_out'));
    } finally {
      this.signingOut = false;
    }
  }

  @Builder
  private menuItem(label: Resource, icon: Resource, index: number) {
    Button() {
      Column({ space: 3 }) {
        Image(icon).width(24).height(24).opacity(this.selectedTab === index ? 1 : 0.65)
        Text(label).fontSize(12).fontColor(this.selectedTab === index ? '#13654C' : '#52665D')
      }.width('100%')
    }
    .layoutWeight(1).height(58).backgroundColor(Color.Transparent)
    .accessibilityText(label).onClick(() => { this.selectedTab = index; })
  }

  build() {
    NavDestination() {
      Column() {
        Stack({ alignContent: Alignment.TopStart }) {
          if (this.serverAddress.length > 0) {
           SonicoreLibrary({ serverAddress: this.serverAddress,
             onQueue: (track: SonicoreTrack): boolean => this.appendTrack(track),
            onPlay: (tracks: SonicoreTrack[], trackId: string) => { this.play(tracks, trackId); } })
            .visibility(this.selectedTab === 0 ? Visibility.Visible : Visibility.None)
           SonicorePlayer({ serverAddress: this.serverAddress, queue: this.queue, playRequest: this.playRequest,
             playRevision: this.playRevision })
            .visibility(this.selectedTab === 1 ? Visibility.Visible : Visibility.None)
          SonicoreUser({ serverAddress: this.serverAddress,
            onPlay: (tracks: SonicoreTrack[], trackId: string) => { this.play(tracks, trackId); },
            onSignOut: () => { this.exitAccount(); }, onManageServers: () => {
              if (!this.signingOut) {
                this.homeStack.pop();
              }
            } })
            .visibility(this.selectedTab === 2 ? Visibility.Visible : Visibility.None)
          } else {
            Column({ space: 12 }) {
              Text($r('app.string.no_server')).fontSize(16).fontColor('#52665D')
              Button($r('app.string.back_servers')).onClick(() => { this.homeStack.pop(); })
            }.padding(24)
          }
        }.layoutWeight(1).width('100%')
        Text(this.signOutError).fontSize(14).fontColor('#A42121').padding(8)
          .visibility(this.signOutError ? Visibility.Visible : Visibility.None)
        Row() {
          this.menuItem($r('app.string.songs'), $r('app.media.nav_songs'), 0)
          this.menuItem($r('app.string.player'), $r('app.media.nav_player'), 1)
          this.menuItem($r('app.string.user'), $r('app.media.nav_user'), 2)
        }.width('100%').backgroundColor('#FFFFFF').border({ width: { top: 1 }, color: '#DCE6E0' })
      }.width('100%').height('100%').backgroundColor('#E9F0EC')
    }
    .hideTitleBar(true)
    .onBackPressed((): boolean => this.signingOut)
    .onReady((context: NavDestinationContext) => {
      this.homeStack = context.pathStack;
      this.serverAddress = typeof context.pathInfo.param === 'string' ? context.pathInfo.param : '';
    })
  }
}

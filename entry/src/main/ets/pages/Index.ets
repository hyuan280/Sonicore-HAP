import { common } from '@kit.AbilityKit';
import { normalizeSonicoreUrl, SonicoreClient, SonicoreSession } from '../server/SonicoreClient';
import { SonicoreServerProfile, SonicoreServerStore } from '../server/SonicoreServerStore';
import { refreshSession, rememberSession, signOut, sonicoreSessions } from '../server/SonicoreSessions';
import { sonicoreString } from '../SonicoreStrings';

const INK: string = '#14251F';
const MUTED: string = '#52665D';
const GREEN: string = '#13654C';
const FIELD: string = '#EDF3F0';
const PAPER: string = '#FFFFFF';

enum SonicoreScreen {
  Loading,
  StorageError,
  Address,
  Login,
  Servers
}

@Entry
@Component
struct Index {
  @State private screen: SonicoreScreen = SonicoreScreen.Loading;
  @State private profiles: SonicoreServerProfile[] = [];
  @State private addressInput: string = '';
  @State private loginAddress: string = '';
  @State private usernameInput: string = '';
  @State private passwordInput: string = '';
  @State private removalAddress: string = '';
  @State private busy: boolean = false;
  @State private message: string = '';
  @State private notice: string = '';
  private libraryStack: NavPathStack = new NavPathStack();

  aboutToAppear(): void {
    this.loadServers();
  }

  onBackPress(): boolean {
    if (this.libraryStack.size() > 0) {
      this.libraryStack.pop();
      return true;
    }
    if (this.busy || this.screen === SonicoreScreen.Loading) {
      return true;
    }
    if (this.removalAddress) {
      this.removalAddress = '';
      this.message = '';
      return true;
    }
    if (this.screen === SonicoreScreen.Login ||
      (this.screen === SonicoreScreen.Address && this.profiles.length > 0)) {
      this.backToServersOrAddress();
      return true;
    }
    return false;
  }

  private async loadServers(): Promise<void> {
    this.screen = SonicoreScreen.Loading;
    this.message = '';
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    if (context) {
      try {
        this.profiles = await SonicoreServerStore.load(context);
        this.screen = this.profiles.length > 0 ? SonicoreScreen.Servers : SonicoreScreen.Address;
        return;
      } catch (_) {
        this.message = sonicoreString($r('app.string.err_saved_servers'));
      }
    } else {
      this.message = sonicoreString($r('app.string.err_app_data'));
    }
    this.screen = SonicoreScreen.StorageError;
  }

  private addServer(): void {
    this.addressInput = '';
    this.usernameInput = '';
    this.passwordInput = '';
    this.message = '';
    this.notice = '';
    this.screen = SonicoreScreen.Address;
  }

  private backToServersOrAddress(): void {
    this.message = '';
    this.passwordInput = '';
    this.screen = this.profiles.length > 0 ? SonicoreScreen.Servers : SonicoreScreen.Address;
  }

  private async connect(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.message = '';
    try {
      const address: string = normalizeSonicoreUrl(this.addressInput);
      await SonicoreClient.checkServer(address);
      const saved: SonicoreServerProfile | undefined = this.profiles.find((profile: SonicoreServerProfile) =>
        profile.address === address);
      await this.openServer(address, saved?.username ?? '');
    } catch (error) {
      this.message = error instanceof Error ? error.message : sonicoreString($r('app.string.err_connect'));
    } finally {
      this.busy = false;
    }
  }

  private async openServer(address: string, username: string): Promise<void> {
    this.message = '';
    this.notice = '';
    this.addressInput = address;
    const existing: SonicoreSession | undefined = sonicoreSessions.get(address);
    if (existing) {
      this.openSongs(address);
      return;
    }
    this.loginAddress = address;
    this.usernameInput = username;
    this.passwordInput = '';
    this.screen = SonicoreScreen.Login;
    if (username && address.startsWith('https://')) {
      this.busy = true;
      try {
        if (await refreshSession(address)) {
          this.openSongs(address);
        }
      } catch (_) {
        this.message = sonicoreString($r('app.string.err_restore_retry'));
      } finally {
        this.busy = false;
      }
    }
  }

  private openSongs(address: string): void {
    this.screen = SonicoreScreen.Servers;
    this.libraryStack.pushPathByName('SonicoreSongs', address);
  }

  private async removeServer(): Promise<void> {
    const address: string = this.removalAddress;
    if (this.busy || !address) {
      return;
    }
    this.busy = true;
    this.message = '';
    this.notice = '';
    try {
      const context: common.Context | undefined = this.getUIContext().getHostContext();
      if (!context) {
        throw new Error(sonicoreString($r('app.string.err_app_data')));
      }
      const remaining: SonicoreServerProfile[] = this.profiles.filter((profile: SonicoreServerProfile) =>
        profile.address !== address);
      await signOut(address, false);
      await SonicoreServerStore.save(context, remaining);
      this.profiles = remaining;
      this.removalAddress = '';
      if (remaining.length === 0) {
        this.addServer();
      }
    } catch (_) {
      this.message = sonicoreString($r('app.string.err_remove_server'));
    } finally {
      this.busy = false;
    }
  }

  private async login(): Promise<void> {
    if (this.busy) {
      return;
    }
    const username: string = this.usernameInput.trim();
    if (!username || !this.passwordInput) {
      this.message = sonicoreString($r('app.string.enter_credentials'));
      return;
    }
    this.busy = true;
    this.message = '';
    const address: string = this.loginAddress;
    try {
      const auth: SonicoreSession = await SonicoreClient.signIn(address, username, this.passwordInput);
      this.passwordInput = '';
      const updated: SonicoreServerProfile[] = this.profiles.filter((profile: SonicoreServerProfile) =>
        profile.address !== address);
      updated.push({ address: address, username: auth.username });
      try {
        const context: common.Context | undefined = this.getUIContext().getHostContext();
        if (!context) {
          throw new Error(sonicoreString($r('app.string.err_app_data')));
        }
        await SonicoreServerStore.save(context, updated);
      } catch (_) {
        this.notice = sonicoreString($r('app.string.err_save_address'));
      }
      this.profiles = updated;
      try {
        await rememberSession(address, auth);
      } catch (_) {
        this.notice = sonicoreString($r('app.string.err_save_credentials'));
      }
      this.openSongs(address);
    } catch (error) {
      this.passwordInput = '';
      this.message = error instanceof Error ? error.message : sonicoreString($r('app.string.err_login'));
    } finally {
      this.busy = false;
    }
  }

  @Builder
  private addressForm() {
    Column({ space: 14 }) {
      Text($r('app.string.connect_server')).fontSize(25).fontWeight(FontWeight.Bold).fontColor(INK)
      Text($r('app.string.connect_hint')).fontSize(15).fontColor(MUTED)
      Text($r('app.string.server_address')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK)
      TextInput({ text: this.addressInput, placeholder: 'https://music.example.com' })
        .id('serverAddress')
        .accessibilityText($r('app.string.server_address'))
        .width('100%').height(50).backgroundColor(FIELD).fontColor(INK).placeholderColor(MUTED)
        .enabled(!this.busy)
        .onChange((input: string) => { this.addressInput = input; this.message = ''; })
        .onSubmit(() => { this.connect(); })
      Button(this.busy ? $r('app.string.connecting') : $r('app.string.connect_server'))
        .id('connectServer')
        .width('100%').height(48).backgroundColor(GREEN).enabled(!this.busy)
        .onClick(() => { this.connect(); })
      Button($r('app.string.back_servers')).width('100%').height(44).backgroundColor(FIELD).fontColor(GREEN)
        .enabled(!this.busy).visibility(this.profiles.length > 0 ? Visibility.Visible : Visibility.None)
        .onClick(() => { this.backToServersOrAddress(); })
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(20).backgroundColor(PAPER).borderRadius(20)
    .visibility(this.screen === SonicoreScreen.Address ? Visibility.Visible : Visibility.None)
  }

  @Builder
  private loginForm() {
    Column({ space: 14 }) {
      Text($r('app.string.login_sonicore')).fontSize(25).fontWeight(FontWeight.Bold).fontColor(INK)
      Text(this.loginAddress).fontSize(14).fontColor(MUTED).width('100%')
      Text($r('app.string.http_warning'))
        .fontSize(14).fontColor('#844200').lineHeight(20)
        .visibility(this.loginAddress.startsWith('http://') ? Visibility.Visible : Visibility.None)
      Text($r('app.string.username')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK)
      TextInput({ text: this.usernameInput, placeholder: $r('app.string.enter_username') }).id('loginUsername')
        .accessibilityText($r('app.string.username'))
        .width('100%').height(50).backgroundColor(FIELD).fontColor(INK).placeholderColor(MUTED)
        .enabled(!this.busy)
        .onChange((input: string) => { this.usernameInput = input; this.message = ''; })
      Text($r('app.string.password')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK)
      TextInput({ text: this.passwordInput, placeholder: $r('app.string.enter_password') }).id('loginPassword')
        .accessibilityText($r('app.string.password')).type(InputType.Password).copyOption(CopyOptions.None)
        .width('100%').height(50).backgroundColor(FIELD).fontColor(INK).placeholderColor(MUTED)
        .enabled(!this.busy)
        .onChange((input: string) => { this.passwordInput = input; this.message = ''; })
      Button(this.loginAddress.startsWith('http://') ? $r('app.string.login_http') : $r('app.string.login')).id('signIn')
        .width('100%').height(48).backgroundColor(GREEN).enabled(!this.busy)
        .visibility(this.busy ? Visibility.None : Visibility.Visible)
        .onClick(() => { this.login(); })
      Button($r('app.string.logging_in')).width('100%').height(48).backgroundColor(GREEN).enabled(false)
        .visibility(this.busy ? Visibility.Visible : Visibility.None)
      Button($r('app.string.back')).width('100%').height(44).backgroundColor(FIELD).fontColor(GREEN).enabled(!this.busy)
        .onClick(() => { this.backToServersOrAddress(); })
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(20).backgroundColor(PAPER).borderRadius(20)
    .visibility(this.screen === SonicoreScreen.Login ? Visibility.Visible : Visibility.None)
  }

  @Builder
  private serverList() {
    Column({ space: 14 }) {
      Text($r('app.string.my_servers')).fontSize(25).fontWeight(FontWeight.Bold).fontColor(INK)
      Column({ space: 10 }) {
        Text($r('app.string.remove_question')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(INK)
        Text(this.removalAddress).fontSize(14).fontColor(MUTED)
        Text($r('app.string.remove_hint')).fontSize(14).fontColor(MUTED)
        Row({ space: 10 }) {
          Button($r('app.string.cancel')).backgroundColor(PAPER).fontColor(INK).enabled(!this.busy)
            .onClick(() => { this.removalAddress = ''; this.message = ''; })
          Button(this.busy ? $r('app.string.removing') : $r('app.string.confirm_remove'))
            .backgroundColor('#A42121').enabled(!this.busy)
            .onClick(() => { this.removeServer(); })
        }
      }.width('100%').padding(14).alignItems(HorizontalAlign.Start).borderRadius(12).backgroundColor(FIELD)
      .visibility(this.removalAddress ? Visibility.Visible : Visibility.None)
      ForEach(this.profiles, (profile: SonicoreServerProfile) => {
        Row({ space: 8 }) {
          Button({ type: ButtonType.Normal }) {
            Column({ space: 4 }) {
              Text(profile.address).width('100%').fontSize(15).fontWeight(FontWeight.Medium).fontColor(INK)
              Text(profile.username).width('100%').fontSize(14).fontColor(MUTED)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }
          .layoutWeight(1).padding(14).borderRadius(12).backgroundColor(FIELD)
          .enabled(!this.removalAddress && !this.busy)
          .onClick(() => { this.openServer(profile.address, profile.username); })
          Button($r('app.string.remove')).height(44).backgroundColor(FIELD).fontColor('#A42121')
            .enabled(!this.removalAddress && !this.busy)
            .onClick(() => { this.removalAddress = profile.address; this.message = ''; this.notice = ''; })
        }
        .width('100%')
      }, (profile: SonicoreServerProfile): string => `${profile.address}\n${profile.username}`)
      Button($r('app.string.add_server')).id('addServer').width('100%').height(48).backgroundColor(GREEN)
        .enabled(!this.removalAddress && !this.busy)
        .onClick(() => { this.addServer(); })
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(20).backgroundColor(PAPER).borderRadius(20)
    .visibility(this.screen === SonicoreScreen.Servers ? Visibility.Visible : Visibility.None)
  }

  @Builder
  private serverManagement() {
    Scroll() {
      Column({ space: 16 }) {
        Text('SONICORE').fontSize(15).fontWeight(FontWeight.Bold).letterSpacing(3).fontColor(GREEN)
        Text($r('app.string.connect_library')).fontSize(32).fontWeight(FontWeight.Bold).fontColor(INK)
        Text($r('app.string.loading_servers')).fontSize(15).fontColor(MUTED)
          .visibility(this.screen === SonicoreScreen.Loading ? Visibility.Visible : Visibility.None)
        this.addressForm()
        this.loginForm()
        this.serverList()
        Text(this.message).id('serverError').fontSize(14).fontColor('#A42121').width('100%')
          .visibility(this.message ? Visibility.Visible : Visibility.None)
        Text(this.notice).fontSize(14).fontColor(MUTED).width('100%')
          .visibility(this.notice ? Visibility.Visible : Visibility.None)
        Button($r('app.string.retry')).width('100%').height(48).backgroundColor(GREEN)
          .visibility(this.screen === SonicoreScreen.StorageError ? Visibility.Visible : Visibility.None)
          .onClick(() => { this.loadServers(); })
      }
      .padding({ top: 32, bottom: 28, left: 22, right: 22 }).width('100%').constraintSize({ maxWidth: 520 })
      .alignItems(HorizontalAlign.Start)
    }
    .align(Alignment.Top).scrollBar(BarState.Auto).width('100%').height('100%').backgroundColor('#E9F0EC')
  }

  build() {
    Navigation(this.libraryStack) {
      this.serverManagement()
    }
    .mode(NavigationMode.Stack)
    .hideTitleBar(true)
    .width('100%')
    .height('100%')
  }
}

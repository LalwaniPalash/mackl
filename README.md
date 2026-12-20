# Mackl

![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-blue.svg)
![Version](https://img.shields.io/badge/version-0.1.0-green.svg)

Control your Mac from your iPhone or Android phone: its screen, a trackpad, the keyboard and a real terminal, over your own Tailscale network.
No account, no relay server, no subscription.

![Mackl on an iPhone: a Mac's screen in landscape, and the terminal with its key row](docs/media/hero.png)

![Connecting to a Mac, moving its cursor from the phone, then running tests in the terminal](docs/media/demo.gif)

<sub>Recorded in the iPhone simulator with a demo desktop. Waiting and typing are shortened. [Video](docs/media/demo.mp4)</sub>

## What you get

- **Screen**: the Mac's display streamed with WebRTC, with sound.
- **Trackpad**: tap to click, two fingers to scroll or right-click, three-finger swipes for Spaces and Mission Control.
- **Terminal**: a login shell inside tmux with a key row (Esc, Tab, Ctrl, arrows). It survives disconnects and
  network changes, so Claude Code or a long build keeps running.
- **Clipboard, files, windows**: copy between phone and Mac, grab files from Desktop and Downloads, pick a window to zoom into.
- **Alerts**: a push notification on the phone when a command on the Mac asks for one while you are away from it, such as a finished build.
- **Several Macs** in one Home Screen app.

## Install

You need macOS 15 or newer, an iPhone with iOS 26 or newer or an Android phone, and [Tailscale](https://tailscale.com/download) signed in on both.

1. Download `Mackl-0.1.0.dmg` from [Releases](https://github.com/LalwaniPalash/mackl/releases), open it and drag Mackl to Applications.
2. Open Mackl. macOS says it could not verify the app, because it is not notarized by Apple. Click Done, then go to
   System Settings > Privacy & Security, scroll down and click **Open Anyway**.
3. Mackl's panel opens from the menu bar. Click **Set up Tailscale** if it shows that button, then grant **Screen Recording** and **Accessibility**.
4. Scan the QR code with the phone's camera and add the page to the Home Screen: Share > **Add to Home Screen** on an iPhone, the browser's menu on Android. Open Mackl from the Home Screen.

Mackl starts at login from then on. You grant the two permissions once. Updates keep them.

### From source

```bash
git clone https://github.com/LalwaniPalash/mackl && cd mackl/web
npm ci && npm run build && cd ..
agent/script/install.sh --from-source
```

This needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen). Without your own signing certificate the build is ad-hoc signed, and macOS
forgets both permissions each time you rebuild. [CONTRIBUTING.md](CONTRIBUTING.md) says how to set a certificate.

## Use

Everything is in the menu bar panel: the on/off switch, the QR code, permissions and updates. If you hid the icon, open Mackl from Applications to get the panel back.

- **Before you leave the Mac.** Keep the lid open and stop it from sleeping: System Settings > Battery > Options (Energy on a desktop Mac), turn on
  "Prevent automatic sleeping when the display is off". A MacBook does this only on its power adapter.
- **Lost a phone?** Click "Unpair all phones…". The old pairing link stops working and every phone has to scan the new code.
- **Another Mac.** Install Mackl there, then tap **Add a Mac** in the phone app and scan its QR code, or paste its link.
- **Send an alert to the phone.** It goes out only if nobody has touched the Mac for 2 minutes. Set `MACKL_NOTIFY_ALWAYS=1` to send it anyway.

  ```bash
  /Applications/Mackl.app/Contents/MacOS/Mackl notify "Build done" "web: 0 errors"
  ```

## Updates

Once a day Mackl asks GitHub whether there is a new release. It installs nothing until you click "Update to ..." in the panel, and a switch there
turns the daily check off. Before it replaces itself, Mackl checks that the download carries the release signature and the same certificate as the copy you run.

## Uninstall

Choose Quit Mackl in the panel, then run:

```bash
rm ~/Library/LaunchAgents/com.palashlalwani.mackl.plist
rm -r /Applications/Mackl.app ~/Library/Application\ Support/Mackl ~/Library/Logs/Mackl
tailscale serve --https=443 off
```

The last line stops Tailscale from forwarding port 443 to Mackl. Skip it if you serve something else there.

## How it works

A small agent runs on the Mac as a launch agent and listens on 127.0.0.1:47800 only. `tailscale serve` makes it
reachable over HTTPS from your tailnet. The phone app (hosted at mackl.palashlalwani.com, and also served by each
Mac) opens a WebSocket to the Mac, proves it holds the pairing token, then gets the screen as a WebRTC video track
and sends input, terminal bytes and sound over WebRTC data channels. Nothing goes through a server we run: the
hosted page is static files, and the stream flows between your devices inside your tailnet. Two things leave it: the daily update check goes to GitHub,
and alerts reach the phone through Apple's or Google's push service, encrypted.

## What it does not do

- Wake a sleeping Mac, or work with a MacBook's lid closed. A screen that has only gone dark is fine: connecting turns it back on.
- Work without Tailscale (or another way to reach the Mac over HTTPS). There is no relay.
- Control a Windows or Linux computer. The computer has to be a Mac.
- Replace screen sharing for video: it targets low latency over quality.

## Security

The pairing link is a key to your Mac. Read [SECURITY.md](SECURITY.md) before you expose anything.

## Licence

MIT. See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

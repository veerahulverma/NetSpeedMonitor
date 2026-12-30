# NetSpeed Monitor for Mac

Your internet speed, live in the menu bar. The same features as the Windows app, written for macOS.

**Needs:** macOS 13 or later, Apple silicon or Intel.

| | |
|---|---|
| **Live speed** | Upload and download speed in the menu bar. |
| **Speed test** | Click the speed to test every connected network. |
| **Auto-switch** | Internet down? Your Mac moves to your next connection, then back again. |
| **Combined internet** | Use Ethernet, Wi-Fi and your phone together. |
| **Ad blocker** | Blocks ad, tracker and malware sites in every browser and app. |
| **DNS changer** | Cloudflare, Google, AdGuard, Quad9 and more, with a speed test. |

## Install

1. Download [NetSpeedMonitor.dmg](https://github.com/veerahulverma/NetSpeedMonitor/releases/latest/download/NetSpeedMonitor.dmg), open it and drag the app to **Applications**.
2. Open the app. macOS blocks it the first time, because it is not registered with Apple.
3. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.

Before you delete the app, click **Settings → Undo all**. It puts your network settings back to normal.

## What it changes on your Mac

Nothing, until you switch a feature on.

| Feature | Change | Undone when |
|---|---|---|
| Auto-switch | Order of networks | You switch it off or quit |
| Combined internet | Automatic proxy setting | You switch it off or quit, or if the app crashes |
| DNS | DNS servers of each network | You choose Automatic |
| Ad blocker | Its own section in `/etc/hosts` | You switch it off |

The ad blocker needs your Mac password. macOS asks for it in its own window; the app never sees it.

Combined internet covers Safari, Chrome and most apps. Apps that ignore the proxy setting, such as some games and
Terminal commands, keep using one network.

## Build from source

```bash
mac/build.sh
```

Needs only Apple's command line tools (`xcode-select --install`). The result is in `mac/dist`.

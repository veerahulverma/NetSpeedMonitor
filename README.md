<h1 align="center">NetSpeed Monitor</h1>

<p align="center"><b>Your internet speed, live on the Windows taskbar or the Mac menu bar.</b><br>
Test, switch and combine your connections from one small free app.</p>

<p align="center">
  <a href="https://github.com/veerahulverma/NetSpeedMonitor/releases/latest"><img alt="Latest version" src="https://img.shields.io/github/v/release/veerahulverma/NetSpeedMonitor?label=version"></a>
  <img alt="Windows 10 and 11" src="https://img.shields.io/badge/Windows-10%20%7C%2011-0078d4">
  <img alt="macOS 13 or later" src="https://img.shields.io/badge/macOS-13%2B-555555">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/github/license/veerahulverma/NetSpeedMonitor"></a>
</p>

<p align="center"><b><a href="https://github.com/veerahulverma/NetSpeedMonitor/releases/latest/download/NetSpeedMonitor-Setup.exe">⬇ Download for Windows</a></b> &nbsp;·&nbsp;
<b><a href="https://github.com/veerahulverma/NetSpeedMonitor/releases/latest/download/NetSpeedMonitor.dmg">⬇ Download for Mac</a></b> &nbsp;·&nbsp;
<a href="https://github.com/veerahulverma/NetSpeedMonitor/releases/latest/download/NetSpeedMonitor.exe">Portable version</a> &nbsp;·&nbsp;
<a href="CHANGELOG.md">What's new</a></p>

![NetSpeed Monitor: dashboard, speed test and live speed on the taskbar](docs/hero.png)

## What it does

| | |
|---|---|
| **Live speed** | Upload and download speed next to the clock, in the same font and colour. |
| **Speed test** | Click the speed to test every connected network and see which is fastest. |
| **Auto-switch** | Internet down? Windows moves to your next connection, then back again. |
| **Combined internet** | Use Ethernet, Wi-Fi and your phone together. |
| **Ad blocker** | Blocks ad, tracker and malware sites in every browser and app. |
| **DNS changer** | Cloudflare, Google, AdGuard, Quad9 and more, with a speed test. |

**Small:** the installer is under 500 KB and needs nothing else.<br>
**Private:** no account and no tracking code. [See what it connects to](#what-it-connects-to).

## See it

**On the taskbar**

![Live upload and download speed on the Windows taskbar](docs/taskbar.gif)

**Test every connection**

![Speed test results for Ethernet, Wi-Fi and a phone](docs/speed-test.png)

**Choose which connection comes first**

![Connections in order of preference, with auto-switch on](docs/connections.png)

<sub>The pictures show the real app with sample numbers.</sub>

## Install

1. Download [NetSpeedMonitor-Setup.exe](https://github.com/veerahulverma/NetSpeedMonitor/releases/latest/download/NetSpeedMonitor-Setup.exe) and run it.
2. Windows may show a warning, because the file is not code-signed. Click **More info**, then **Run anyway**.
3. Your speed appears on the taskbar. Click it to run a speed test.

For scripts, `NetSpeedMonitor-Setup.exe /quiet` installs without a window (run it as administrator; add
`/dir="C:\folder"` for another folder). The exit code is 0 when it worked.

To remove it, open **Settings → Apps → Installed apps → NetSpeed Monitor**.

## On a Mac

Download [NetSpeedMonitor.dmg](https://github.com/veerahulverma/NetSpeedMonitor/releases/latest/download/NetSpeedMonitor.dmg) and follow the [steps for Mac](mac/README.md#install). It has the same features and needs macOS 13 or later.

## Good to know

- **Combined internet** speeds up pages, streaming and downloads that use many connections. A single connection
  still uses one network, unless you set up the optional [bonding server](docs/details.md#features).
- **Auto-switch, the ad blocker and the DNS changer** need administrator rights.
- **Ads from the same site as the content**, such as YouTube video ads, can't be blocked this way.

[How every feature works](docs/details.md)

## What it connects to

- **Cloudflare** (`speed.cloudflare.com`) when you run a speed test.
- **1.1.1.1, 8.8.8.8 and 9.9.9.9** to check that each connection has working internet.
- **GitHub** for the ad-block list, if you turn it on, and for the developer's name and photo on the About page (loaded when the app window opens).
- **Your own bonding server**, if you set one up.

## Build from source
```powershell
powershell -ExecutionPolicy Bypass -File build.ps1
```
Uses the C# compiler included with Windows (.NET Framework 4.x); no SDK or downloads required.
Output: `dist\NetSpeedMonitor-Setup.exe` (installer) and `dist\NetSpeedMonitor.exe` (portable).

To publish a new version: raise the version in `src\Program.cs`, add it to `CHANGELOG.md`, then run `release.ps1` (builds, pushes, waits for the Mac app that GitHub builds, and creates the GitHub release with its download links).

| Folder | Contents |
|---|---|
| `src\` | The app (WinForms + WPF text rendering) |
| `setup\` | The installer (embeds the app) |
| `tools\` | Icon generator used by the build |
| `mac\` | The Mac app (Swift) |
| `server\` | Bonding server script (runs on your own Linux server) |

## Help and ideas

Found a bug or want a feature? [Open an issue](https://github.com/veerahulverma/NetSpeedMonitor/issues).

If NetSpeed Monitor is useful to you, a ⭐ helps other people find it.

---

Made by [Rahul Verma](https://irahul.net) in Khakhreru, Fatehpur, India · [MIT license](LICENSE)

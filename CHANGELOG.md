# Changelog

Downloads for every published version are on the
[Releases page](https://github.com/veerahulverma/NetSpeedMonitor/releases).

## 1.7.0 — 30 Dec 2026
[Download installer](https://github.com/veerahulverma/NetSpeedMonitor/releases/download/v1.7.0/NetSpeedMonitor-Setup.exe) ·
[Portable exe](https://github.com/veerahulverma/NetSpeedMonitor/releases/download/v1.7.0/NetSpeedMonitor.exe) ·
[Mac app](https://github.com/veerahulverma/NetSpeedMonitor/releases/download/v1.7.0/NetSpeedMonitor.dmg) ·
[Bonding server script](https://github.com/veerahulverma/NetSpeedMonitor/releases/download/v1.7.0/nsm-bond-server.py)
- **New: NetSpeed Monitor for Mac**, with the same features, for macOS 13 or later on Apple silicon and Intel.
  See the [steps to install it](https://github.com/veerahulverma/NetSpeedMonitor/blob/main/mac/README.md#install).
- The Windows app has no changes in this version.

## 1.6.0 — 29 Dec 2026
[Download installer](https://github.com/veerahulverma/NetSpeedMonitor/releases/download/v1.6.0/NetSpeedMonitor-Setup.exe) ·
[Portable exe](https://github.com/veerahulverma/NetSpeedMonitor/releases/download/v1.6.0/NetSpeedMonitor.exe) ·
[Bonding server script](https://github.com/veerahulverma/NetSpeedMonitor/releases/download/v1.6.0/nsm-bond-server.py)
- **Silent install** for scripts and package managers: `NetSpeedMonitor-Setup.exe /quiet`, with `/dir="C:\folder"`
  for another folder. An update keeps your folder, desktop shortcut and start at sign-in.

## 1.5.0 — 26 Nov 2026
[Download installer](https://github.com/veerahulverma/NetSpeedMonitor/releases/download/v1.5.0/NetSpeedMonitor-Setup.exe) ·
[Portable exe](https://github.com/veerahulverma/NetSpeedMonitor/releases/download/v1.5.0/NetSpeedMonitor.exe) ·
[Bonding server script](https://github.com/veerahulverma/NetSpeedMonitor/releases/download/v1.5.0/nsm-bond-server.py)
- **Bonding server (optional, with its own on/off switch)**: combined speed *and* one IP, even for a single
  download. Every connection is split over all networks to your own server, which joins the pieces and talks to
  websites from its one IP. If the server can't be reached, normal Combined internet is used automatically.
- One-file Python server (`server/nsm-bond-server.py`) that installs itself as an always-on service.
- Built-in step-by-step guide for a free Oracle Cloud server, "Save server script" and "Copy install command".
- The bonding password is stored encrypted (Windows DPAPI, readable only by your Windows account).

## 1.4.1
- Combined internet: a network is no longer dropped after a single failed health check.
- Load is shared by each network's measured speed, so a slower network still gets a fair share.
- Even balancing when many connections start at the same moment.

## 1.4.0
- Combined internet now works for the **whole PC** through the Windows proxy setting (no PAC file, no extra software).
- Safety: a watchdog, a sign-in restore task and shutdown handling put the normal settings back if the app ever stops.

## 1.3.3
- **Speed boost sites**: speed test sites (Speedtest.net/Ookla, Cloudflare) spread every connection over all
  networks, so browser speed tests show the combined speed.
- Fixed Chrome ignoring the combined setting.

## 1.3.2
- **IP-safe sites**: every part of a website is kept on one network for 12 hours, so sites that check your IP
  don't log you out.
- **Never-combine list**, pre-filled with major banks, payment and trading sites, and editable.

## 1.3.1
- Faster Combined internet and a more accurate combined speed test.

## 1.3.0
- **Combined internet**: uses all connected networks at the same time with a built-in load balancer.

## 1.2.0
- **Ad blocker** for every browser and app, with your own block list and an allow list.
- **DNS changer** (Cloudflare, Google, AdGuard, Quad9, OpenDNS, custom) with a DNS speed test.

## 1.1.0
- The taskbar speed no longer disappears while you use the taskbar; smaller arrows.
- **Speed test for every connection**, opened by clicking the taskbar speed, in a compact phone-style view with
  an expand button for the full app.
- Speed test history saved with date and time.
- Complete modern redesign with a sidebar menu; light/dark theme following Windows.
- Lock position so the taskbar speed can't move.
- About page with the developer's live GitHub photo; now open source (MIT).

## 1.0.0
- Live upload and download speed on the taskbar, on the left or right side, in the same font and colour as
  the Windows clock, docked in a fixed slot like the tray icons.
- Auto-switch to your preferred internet connection, with failover.
- Installer for any Windows 10/11 PC.

Builds of versions before 1.5.0 were not kept, so they are not available to download.
Every feature listed above is included in 1.5.0.

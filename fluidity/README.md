# Fluidity

Fluidity is a focused iOS app for tuning SpringBoard's app open/close animation
speed and the transition wallpaper zoom live. It uses the Terminus kernel
exploit.

> **已添加对 iPhone 15 Pro Max（15pm，`iPhone16,2`）iOS 27.0.1（`24A446`）系统的适配，仅保留动画速度与壁纸缩放两项功能。**
> **iPhone 15 Pro Max (15pm, `iPhone16,2`) / iOS 27.0.1 (`24A446`) support added, with only animation speed and wallpaper zoom.**
>
> 未签名 IPA：[latest release](https://github.com/yc2334756386-tech/Fluidity-15PM/releases/latest/download/Fluidity-unsigned.ipa)

## Supported devices

Animation speed and wallpaper zoom are available only on the exact
device/build pairs with a verified RemoteCall offset table:

| Device | iOS version | Build |
| --- | --- | --- |
| iPhone Duo (`iPhone19,4`) | 27.1 | `24A94425` |
| iPhone Duo (`iPhone19,4`) | 27.1 | `24A94232` |
| iPhone Duo (`iPhone19,4`) | 27.2.1 | `24B91034` |
| iPhone 18 Pro (`iPhone19,2`) | 27.0.1 | `24A446` |
| iPhone 18 Pro Max (`iPhone19,3`) | 27.0.1 | `24A446` |
| iPhone 17 Pro (`iPhone18,1`) | 27.2.1 | `24B156` |
| iPhone 17 Pro Max (`iPhone18,2`) | 27.2.1 | `24B156` |
| iPhone 17 Pro (`iPhone18,1`) | 27.0.1 | `24A446` |
| iPhone 17 Pro Max (`iPhone18,2`) | 27.0.1 | `24A446` |
| iPhone 17 (`iPhone18,3`) | 27.2.1 | `24B156` |
| iPhone 16e (`iPhone17,5`) | 27.0.1 | `24A446` |
| iPhone 15 Pro Max (`iPhone16,2`) | 27.0.1 | `24A446` |
| iPhone 15 Pro (`iPhone16,1`) | 27.0.1 | `24A446` |
| iPhone 13 Pro (`iPhone14,2`) | 27.0.1 | `24A446` |

The kernel R/W target profile table also carries 34 exact device/build
profiles from the Terminus PRs.  RemoteCall-only targets are listed above;
the additional profiles are available for kernel R/W tools but do not have
a verified RemoteCall offset table yet.

On `iPhone16,1` / `iPhone16,2` and `iPhone14,2` / `24A446`, the legacy 39-bit
VA layout is selected.  `iPhone16,1` and `iPhone16,2` resolve the
`proc_task` and `thread_ro` task offsets from the live kernel at runtime;
`iPhone14,2` uses its direct `proc_task` offset.

## Usage

1. Build and install `Fluidity.xcodeproj`, or install the latest unsigned IPA
   from the download link above.
2. Choose the open and close animation speeds (`1.00x` is stock; lower values
   are slower and smoother, higher values are faster) and tap **应用到 SpringBoard**.
3. Toggle **打开/关闭应用时启用壁纸缩放** and tap **应用壁纸缩放** to restore
   or disable the legacy `1.20x` transition zoom (disabled uses the current
   `1.00x` default).
4. A log is written to `Documents/Fluidity.log` and can be viewed from the
   status section in the app.

Fluidity resolves KASLR, initializes the kernel read/write primitive, connects
to its in-process foreground worker, and uses RemoteCall to divide SpringBoard's
live `SBFluidSwitcherAnimationSettings` response values by the chosen speed. The
wallpaper zoom control edits the live `SBFluidSwitcherAnimationSettings`
`wallpaperScaleInApplication` value and installs the full-screen app-floor
implementation on `SBFullScreenToHomeIconZoomSwitcherModifier` and
`SBHomeScreenZoomSwitcherModifier`, so both opening and closing icon zoom
transitions use it. No respring is required.

Settings are applied live for the current SpringBoard session. If an apply
fails, reboot before retrying. The app interface is localized to Simplified
Chinese.

## Known limitations on iOS 27

The following requests are documented but not exposed as toggles, because no
usable settings switch is exposed and Fluidity's RemoteCall path cannot inject
code into replayd:

- **1080p screen-recording cap:** replayd skips its hardware resolution limiter
  for system recordings (sessionType 5), so a settings-only cap has no effect.
- **iOS 18-style pull-down UI (Control Center and Notification Center):** the
  old UI classes are gone and ControlCenterUI has no style switch.

## Building

- Open `Fluidity.xcodeproj` in Xcode and set your development team.
- The target builds for `arm64e` and iOS 27.0+.
- The kernelcache is downloaded on demand from Apple's firmware CDN by the
  vendored `libgrabkernel2` and cached under the app's Caches directory.

## Cloud build

Every push to `main` builds on GitHub Actions with both `macos-latest` and
`macos-15-intel` runners. Both upload unsigned IPA artifacts, and the
`macos-latest` build publishes a new GitHub Release. The link at the top always
resolves to the latest `Fluidity-unsigned.ipa`.

## Layout

- `Fluidity/FluidityApp.swift`, `ContentView.swift` — SwiftUI interface
- `Fluidity/FluidityRun.m`, `bridging_header.h` — apply pipeline and UI phases
- `Fluidity/remotecall/duo_milestone.{h,m}` — RemoteCall core, animation speed, and wallpaper zoom
- `Fluidity/remotecall/duo_worker_io.{h,m}` — authenticated worker I/O
- `Fluidity/remotecall/offsets_24a94425.h` — exact x1 target layouts
- `sources/krw`, `sources/kaslr` — Terminus kernel read/write and KASLR recovery
- `resources/` — ANE HWX templates
- `third_party/` — libgrabkernel2 and partial (MIT)

## Credits

Based on Terminus by 0xjohnny.

- 0xjohnny for the ANE kernel exploit
- ecc521 for the freed-page KASLR slide resolver
- forcequit for the RemoteCall work
- htrowii for ANE research
- weezerOSINT and Zword
- Alfie CG for libgrabkernel2
- opa334 for XPF and Dopamine
- wh1te4ever for darksword-kexploit-fun
- Siguza for libkrw

## License

Fluidity is licensed under the GNU General Public License 3.0. See
[`LICENSE.txt`](LICENSE.txt). Vendored dependencies keep their own licenses in
`third_party/`.

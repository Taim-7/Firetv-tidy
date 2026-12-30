# Dwell – Fire TV Manager and Launcher

One project with two tools for Android-based Fire TV devices:

- **Dwell Manager (Windows):** discover a TV on your local network, review installed apps and optional cleanup, install or update the launcher, test Private DNS providers, and restore supported recorded changes.
- **Dwell (Fire TV):** an offline, remote-friendly Home app. It shows real installed launchable apps, supports hiding, opening, pinning and arranging tiles, and keeps normal TV Settings and Amazon Home accessible.

## Download and source

**Dwell Manager 2.16.35 for Windows x64**

[Download the portable Windows executable](https://github.com/Taim-7/Firetv-tidy/releases/download/v2.16.35/Dwell-Manager-2.16.35.exe). No installation or compilation is needed. Requirements: Windows PowerShell 5.1 and .NET Framework 4.8.

| Asset | Exact published file | SHA-256 |
|---|---|---|
| Windows x64 Manager | [Dwell-Manager-2.16.35.exe](https://github.com/Taim-7/Firetv-tidy/releases/download/v2.16.35/Dwell-Manager-2.16.35.exe) | `9ea912e72d0a3aa810356fc151fe713c93d37dfbe387466d180679c4f092c0ab` |
| Matching build source | [Dwell-Manager-2.16.35-public-source.zip](https://github.com/Taim-7/Firetv-tidy/releases/download/v2.16.35/Dwell-Manager-2.16.35-public-source.zip) | `3b98a4b77c87c7a0e5eae3b92ee7ee1eed4227b1f21b3ec4bf983bffc42f6707` |

Version 2.16.35 makes app selection independent of the action. Select a row or tick apps, then choose **Disable** or **Uninstall**, with separate reviewed optional preinstalled removal, contextual launcher tools and simpler filters. Uninstall warns about data loss and excludes protected packages. The bundled, previously signed Dwell 1.4.13 TV APK and Manager icon are unchanged. Later launcher changes are not included. Offline regression and reproducible build checks passed; actual Windows and Fire TV behavior has not been physically verified.

The portable Windows EXE is unsigned and has not received Windows Defender clearance. Do not run a file that your security software flags; do not create exceptions or disable protection. For the byte-exact executable build inputs, use the versioned source ZIP above. Older releases remain available for rollback.

## Windows Manager

Requirements: Windows x64, Windows PowerShell 5.1, .NET Framework 4.8, and reviewed Google [Android SDK Platform Tools](https://developer.android.com/tools/releases/platform-tools). No administrator access required.

1. Run a verified Manager. In **PC setup**, select a complete reviewed `adb.exe` folder or review the official Google download. Unknown or altered dependencies are refused. An existing verified ADB path, previous settings and Undo records migrate to `%LOCALAPPDATA%\Dwell`; the older profile and shortcut remain as rollback. To update an older Start shortcut, close the old Manager, open this version and choose **Tools → PC setup → Add or update Start shortcut**. It updates only the shortcut this app owns. The TV launcher is unchanged.
2. **Setup** checks responding ADB endpoints on one selected directly attached private LAN when opened. Multiple eligible networks require your selection. Discovery sends no ADB key or install/setting commands; sleeping or ADB-disabled TVs may not respond. Use **Check TVs** or type a known local IP. Large local networks use a bounded /23 block. A response marked **Needs approval** is not yet a verified Fire TV.
3. Choose **Block ads**, **Manage apps**, or **Install or change launcher** on the welcome page. If not connected, choose **Connect & scan**, approve ADB debugging on the TV if prompted, and wait for the read-only inventory. The selected task opens after a successful, verified scan; no changes occur just by choosing a task. Nothing is installed, disabled, removed or changed by scanning. A network/device change or cancelled scan invalidates the old preview.
4. In **Apps**, search by app name or package. The default view is ordinary apps; **All apps** shows the full inventory, and a Launchers filter appears when another installed launcher is verified. Expand **Filters** for advanced views and sorting. Click one app or tick several, including disabled eligible user apps, then choose **Disable** or **Uninstall**. An explicit review lists the exact packages and consequences before anything changes; incompatible or protected selections are blocked. Ticks remain selected across filters; use **Selected apps** or **Clear selection**. Optional preinstalled removal follows its separate verified firmware review and receipt. **Ad blocking** tests DNS; **Launcher** contains Home setup and verification. Relevant saved changes are available within their own task. **Tools** contains TV settings, PC setup and diagnostics. Ctrl+F searches apps; Ctrl+K finds a page or tool.

### What app actions mean

| Action | Effect / recovery |
|---|---|
| **Hide from Home** | On the Fire TV launcher, Settings → Manage apps. Hides only this Dwell tile. Show it again at any time; does not disable, uninstall or change app data. |
| **Disable on TV** | Windows Manager. Stops the installed app for the current TV user. Data stays; Undo can review restoring its recorded enabled state on the same TV/firmware. Fire OS may refuse. |
| **Hide on TV lists (legacy)** | A distinct older Android API 22 method. App disappears from normal TV lists, not only Dwell. Data stays; recorded visibility can be reviewed for restore. Fire OS may refuse. |
| **Uninstall for this user** | Verified non-protected user app. Deletes this user's app data; reinstalling might not recover it. Normal Cleanup Undo cannot restore deleted APK/data. |
| **Check selected preinstalled removal / Preinstalled apps** | Separate optional retained-firmware path, only for verified eligible originals. It requests data retention and saves a restore receipt; neither data recovery nor future firmware support is guaranteed. |

The Setup recommended review identifies exact uninstall and disable/hide groups. It names both groups when mixed and warns that optional firmware APK retention does not guarantee app data or later recovery. Its uninstall group runs first; the other verified actions continue only if removal results and the remaining plan are rechecked. Discovery, ordinary scans and **Keep removed** never apply changes automatically. **Keep removed** remembers explicitly confirmed eligible optional system-app removals on the same TV. A later scan flags a returned app and requires fresh review. This is not a permanent installation block. Stock Home, Dwell, active accessibility services and protected system software cannot be removed through these flows. Optional user-provided launcher/settings APKs require an exact reviewed local copy; imported files are not automatically installed. The Apps review changes only selected package states; DNS, animation and other settings are reviewed separately in their appropriate tools. The explicit combined **Review apps & DNS** remains available where settings are desired.

### DNS and other tools

Block ads follows the visible steps: **Test providers on this PC**, select an available tested encrypted result from the table, then **Review & apply DNS**. **Check current DNS** verifies the actual state; **Turn off filtering** reviews disabling filters, while **Find saved DNS restore** reviews an available matching saved action, not the same operation. Lookup/TLS times and short HTTPS sample are measured on the Windows PC; DNS name resolution does not prove television playback, actual line speed, or YouTube ad blocking. Tests expire after 15 minutes or a network change. Unsupported/failed providers are not selectable and a connected/unconfirmed VPN blocks public DNS changes. **Check current DNS** is read-only. Existing DNS remains unchanged unless reviewed. DNS tools retain the optional reviewed local personalDNSfilter setup and filter recovery. Other TV tools include settings, app maintenance, screen control using reviewed scrcpy, restart, and recovery. The separate optional media watch can turn off only its explicitly reviewed apps on the selected TV while this session is active; only start it deliberately. It stops on disconnect, scan, Undo or close. Optional downloads require review and exact dependency identities; no unknown executable is run.

## Fire TV launcher

In Manager Setup choose **Install Dwell** or **Update Dwell**. The bundled signed TV APK updates the original `org.firetvtidy.apps` identity in place when the certificate and supported installed version match. No separate APK is needed. The TV app supports Android API 22+ and runs offline without an accessibility service, boot receiver or internet permission. Vega OS devices do not run Android APKs.

The Home screen has two rows of larger app tiles, genuine installed art where usable, local functional icons when unavailable, an actual 12-hour clock, connection indicator and one Settings control. Use the arrows to select a tile, Select to open, and long Select/Menu for direct relevant app actions. Move mode highlights the selected tile and shows only eligible directional arrows, de-emphasizes the other tiles, and previews real swaps in the same dock; OK saves, Back cancels. Nearest same-priority targets in shorter rows remain supported. Arrows and dimming disappear outside Move. The explicit featured app (star) stays first, then pinned favourites (pin), then other apps; manual order within each group is saved. Feature first on Home is a genuine first card, and Clear featured app restores the normal group order. Hiding the featured app remembers the choice without displaying a false card. Move is not offered for the fixed featured card and explains the actual feature-first/pin-boundary or unavailable target instead of silently refusing. On a fresh arrangement only, actual TizenTube then actual YouTube appear first when both are present; if either is missing or hidden, only the available preferred app is promoted. Saved order, features and pins remain authoritative. Settings → Manage apps includes hidden apps, Open, Hide from Home / Show on Home, and direct relevant pin/feature controls. Artwork automatically retains usable genuine installed assets, falling back only for objectively unusable or missing art. The former manual icon choices are no longer exposed or applied; old values remain dormant for rollback and Restore defaults clears them. Each app appears once. Hidden apps can be opened without changing visibility. Requested unwanted packages are hidden conservatively by exact identity; Silk and unknown legitimate installed launchables are not arbitrarily excluded. Existing preferences and order migrate. Settings keeps TV network/settings, appearance, Amazon Home and Exit. See [launcher source guide](TidyApps/README.md) for build and behavior details.

### Home button and startup

Use **Launcher → Set up Home & startup**. It reads actual HOME and recovery capability, not a guessed firmware result. If a trusted standard Home picker or Android role is genuinely available, choose Dwell in normal system UI and verify Amazon Home recovery. If unavailable, Dwell is an ordinary launcher; it cannot forcibly replace stock Home. The optional reviewed [Home on Fire 1.5.2 helper](https://github.com/toolicious/home-on-fire/releases/tag/v1.5.2) may redirect Home or launch at startup only through normal user-enabled TV Accessibility controls, if this firmware exposes them. It is a separate redirect, not the system default. Keep its long-press recovery, use only one override, confirm Home and escape before choosing startup, and verify a real restart. No protected ADB grants, forced stock replacement, or automatic service/boot enabling. **Verify Home button** observes one actual reviewed Home press. [Amazon documents Home as a system button](https://developer.amazon.com/docs/fire-tv/controller-behavior-guidelines.html). Physical device Home/startup remains to be verified on the connected TV.

## Build and checks

The Manager source is in `App/` (PowerShell workflows) and `Windows/` (compiled typed grid/host/payload). The native Java launcher lives in `TidyApps/`. Build the Windows package using the pinned [PowerShell 7.4.19](https://github.com/PowerShell/PowerShell/releases/tag/v7.4.19) and approved Windows reference dependencies:

```powershell
pwsh -NoProfile -File ./Windows/Build-Windows.ps1
```

Use the launcher build instructions separately when updating its APK, keeping the original signing key out of source. Manager embeds an allowlist of exact payload files; `--verify-package` checks it without launching the UI and `--startup-check <fresh-result-path>` is the isolated Windows UI check. Run each `tests/*Tests.ps1` in a separate PowerShell session. Offline and Android framework tests do not establish real Windows rendering, physical Fire TV performance, or antivirus clearance. Dependency and payload checks are integrity controls, not a publisher signature or malware verdict.

The original third-party notices are in [Licences](Licences/) and available through About and licences. No project-wide licence has been selected by the owner; do not infer permission to redistribute from source visibility.

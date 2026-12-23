# Fire TV Tidy

Review apps, manage the launcher and configure Private DNS on a Fire TV from Windows. Scanning shows a preview. The TV stays unchanged until you apply an action.

Developed with AI assistance.

## Set up on Windows

1. [Download FireTV-Tidy.exe for Windows x64](https://github.com/Taim-7/Firetv-tidy/releases/latest/download/FireTV-Tidy.exe). No compilation is needed. Windows PowerShell 5.1 and .NET Framework 4.8 are required.
2. Open the portable, unsigned `FireTV-Tidy.exe`. To add a shortcut, choose **Setup → Add to Start menu**. Select `adb.exe` from a complete [Android SDK Platform Tools](https://developer.android.com/tools/releases/platform-tools) folder, or use the built-in download after reviewing Google's terms.
3. Enter a TV address or choose **Find TVs**. This lists candidates only for the current session. A successful Fire TV scan saves the address. **Scan and preview** (F5) reads the selected TV and lists proposed changes without installing or disabling apps or changing DNS.
4. Apply changes from **Review apps & DNS…** or the specific Apps and DNS actions. Manual setup runs once. **Undo** lists records for this TV first and shows what it can restore.

The main window has three pages: **Start**, **Apps** and **Undo**. Once a TV is scanned, Start shows **Ad blocking** and **TV tools**. The **Activity** button opens the log. Use **Ctrl+F** to find apps by any combination of package, name, state or description. Search can show protected and disabled results without making them eligible for changes. **Add suggested** keeps your existing ticks. **Ctrl+K** finds a page or tool; choosing a result navigates there without applying changes.

The app runs without administrator rights and does not change your execution policy. Windows SmartScreen or local policies may block unsigned software.

## Upgrading

Tidy keeps the existing `%LOCALAPPDATA%\FireTV-Tidy` folder, including saved addresses, DNS choice and Undo journals. The old **Apps & DNS on connect** preference is now paused, and the Start page explains the change. Scanning never applies setup. The previous app-watching option is available explicitly under **TV tools → Show advanced actions → Media app watch…**. It applies to the selected TV only until a new scan, disconnect, Undo, or close. Merely opening Tidy never connects.

Available actions depend on the Android API level and firmware. Android API 22 does not support Private DNS or the required Projectivy version.

## DNS and optional apps

- **Check DNS / VPN** only reads. **Review this DNS…** shows the current and proposed choice. Public DNS is not applied on a connected or unconfirmed VPN. AdGuard in the list is the public `dns.adguard-dns.com` preset, not a personal endpoint. The PC remembers the chosen provider. If none is saved, the setup review can adopt a recognised current preset or propose Control D. A custom host that would be replaced is shown before applying.
- **Set up Local DNS…** reviews use of personalDNSfilter. A missing/invalid APK, refused install, or unconfirmed local VPN leaves existing Private DNS alone. If Android requests VPN consent, start or approve it on the TV, then choose **Set up Local DNS…** again. Saved values and a connected local VPN do not prove filtering.
- **Turn off filters…** shows which Private DNS and local VPN changes it would make. It does not remove the local filter app, edit the router or turn off another application's VPN.
- Mullvad [closed its public encrypted DNS](https://github.com/mullvad/dns-blocklists) on 2 November 2026. Old Base preferences and recovery records are still recognised, but this app will not reactivate the retired resolver.

### Optional APK files

Use **Setup → Import private APK…** to copy your own exact file into Tidy's local data folder. Import checks the length and checksum and does not install anything. The two files are never supplied with a build.

| User-supplied file | Bytes | SHA-256 |
| --- | ---: | --- |
| `Projectivy.Launcher.v.4.72.b.97.minSDK23.apk` | 11,355,888 | `38e2f5f0e93511658328e61c52c5fe926b4feb96b50bfc62625db889cc157152` |
| `FireTV-Settings-1.0.0.apk` | 16,941 | `f5ae68867352c05036531e2b2e3927538a092d55fc66f25b42c94fc90620f7ec` |

Projectivy needs its supplied file for the reviewed install/update or Home-on route. A mismatched signing key is handled separately: **Replace & reset** removes its saved layout and settings. The Settings APK is only needed to add a missing Settings tile. Opening an installed tile or the built-in Fire TV Settings entry does not require that file.

## Build and checks

From the source checkout, run the build with the pinned [PowerShell 7.4.19](https://github.com/PowerShell/PowerShell/releases/tag/v7.4.19). This version and the Windows reference packages are build inputs; neither is shipped as an extra runtime. The build verifies the fixed dependency hashes and embeds a sorted allowlist of app files and licence notices.

```powershell
pwsh -NoProfile -File ./Windows/Build-Windows.ps1
```

**Tools → About and licences…** shows the original [CleanYourTV](Licences/CleanYourTV-MIT.txt) and [TV Detox](Licences/TV-Detox-MIT.txt) notices. This source does not add a project-wide licence.

Run `Offline.Tests.ps1`, `DnsState.Tests.ps1`, `SetupSafety.Tests.ps1` and `FlowPolicy.Tests.ps1` from `tests` in separate PowerShell sessions. They do not run ADB. `FireTV-Tidy.exe --verify-package` checks the embedded file bundle without creating a UI. `FireTV-Tidy.exe --startup-check <fresh-result-path>` constructs and checks its actual Windows UI and the bundled icon in an isolated profile without connecting to a TV.

Where device state and writes are separate, Undo cannot promise a transaction across apps, DNS and installs. New APKs, deleted app data and launcher resets cannot be restored by ordinary cleanup Undo. Keep your records and app installation receipts private.

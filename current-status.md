# Rig Manager on Wine: current status

## Goal

Run an unmodified, normally installed Rig Manager from a fresh upstream Wine
prefix without Proton. Put required compatibility fixes in Wine or other open
source libraries; avoid patched app DLLs, private shims, and copied test modules.

## Verified

- The local Proton build at `build/build-rigm-test/dist/` runs the original
  Rig Manager 4.2.12.1 MSI and original `connectivity.dll` and
  `KemperControlLibrary.dll`. Its Wine changes are in `patches/`.
- A fresh prefix using Wine Mono reproducibly throws `NullReferenceException`
  in `ProfilerControlCenter.FormMain.OnDatasetChanged` when `MyProfiler` is
  added. It had successful USB reads before the exception.
- A private clone of that fresh prefix installed native .NET 4.0 and 4.8 from
  the official installers, without borrowing DLLs from another prefix. Rig
  Manager loaded native `mscoree.dll` and `clr.dll`, logged `Sync completed`
  and `All syncing finished`, raised no new managed exception, and exited with
  status 0. App DLL hashes match the original MSI. See
  the local `rig-manager-logs/direct-dotnet48-20261011T185406Z-9GZOgM9M/`
  and `rig-manager-logs/rerun-20261011T185615Z-WmymVeFr/`.
- This result strongly implicates Wine Mono or its interaction with another
  runtime dependency, but does not isolate a particular Mono defect.
- The user reports that Rig Manager's in-app updater completed installation
  and the updated app worked in the existing 192 DPI Proton prefix. This has
  not yet been verified on standalone Wine.
- All 18 patches apply to upstream Wine 11.0 without conflicts. The patched
  Wine source completes a full headless x86_64 build and private install;
  `wine --version` reports `wine-11.0-18-ge0381cf`. A GUI Wine build,
  standalone prefix installation, and physical USB run are the next
  verification steps.
- A silent MSI attempt in the headless prefix stopped at LaunchConditions;
  its .NET prerequisite search found no runtime. This headless build has no
  Wine Mono package, so the host GUI run must install Mono when prompted.

## Remaining work

- **Standalone Wine validation:** Build upstream Wine with X11 or Wayland and
  WoW64 support, install Rig Manager into a new Wine prefix, and test launch,
  update, and Profiler sync without Proton. The scripts in this repository
  isolate that build and prefix from the working Proton setup.
- **Out-of-box runtime setup:** The successful test still required the
  diagnostic script to remove Wine placeholder links before the official .NET
  installers could replace them. Winetricks' standard `dotnet48` verb fails
  during its `dotnet40` prerequisite without this step. The script also has to
  switch back to Windows 7 after `dotnet40`; otherwise the .NET 4.8 installer
  silently skips installation under Windows 10. Resolve these in Wine
  or an open source dependency setup path, or fix the Mono exception so native
  .NET is unnecessary. Then retest from a fresh prefix.
- **Upstreamable Wine changes:** WinUSB patch 0003 hardcodes this Kemper
  device's interface GUID and needs generic discovery. The local SetupAPI
  `SetupGetThreadLogToken`/setter implementation and the `WM_PARENTNOTIFY`
  workaround for `KemperControlLibrary.dll` also need suitable upstream forms.
- **USB reliability:** On several native-prefix runs, writes completed while
  ten reads stayed pending. Disconnecting and reconnecting the Kemper restored
  sync immediately. The latest fresh-clone run synced successfully; the stall's
  cause remains unknown.
- **Residual logs:** The successful run still reports UPM/FileUpdater XML
  parsing errors and missing view-preference tables. No crash or sync failure
  followed them. The lower editor rendering defect is deferred. An old
  `Application.ExitInternal` exception has not recurred.

`test-fresh-rig-manager.sh` installs and launches the original MSI; its
`--reuse` mode reruns an installed prefix. `test-direct-dotnet48-rig-manager.sh`
contains the diagnostic native-runtime setup. Both save logs under
`rig-manager-logs/` from the directory where they are started.

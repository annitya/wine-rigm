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
  Wine source completes a full x86_64/i386 GUI build and private install
  inside the container; `wine --version` reports `wine-11.0-18-ge0381cf`.
  X11, Wayland, OpenGL, WineUSB, and 32-bit modules are present.
- The container build bundles the Wine Mono 10.4.1 MSI with Wine's expected
  SHA-256 hash. A fresh container prefix installed Mono and then the original
  Rig Manager MSI silently with exit status 0. Installed app DLL hashes match
  the original MSI. Graphical launch and physical USB still need host testing.
- The first standalone Wine host launch showed a generic "missing components"
  repair dialog. Rig Manager's launcher catches every exception and uses that
  text; a separate diagnostic call exposed Wine Mono's actual
  `InvalidProgramException` in `<Module>.Launch()` at IL offset `0x023f`.
- A clone of that prefix, `build/rigm-vanilla-dotnet-9sKpPxMU`, installed
  native .NET 4.0 and 4.8 using standalone Wine and Winetricks in the container.
  The CLR hash and .NET Release value match the verified installer, app files
  are unchanged, and the same diagnostic call returned 0. Host GUI and USB
  validation of this clone is pending. Logs:
  `rig-manager-logs/wine-dotnet-20261011T225843Z-xZ2WIzfk/`.

## Remaining work

- **Standalone Wine validation:** Launch the native .NET clone on the host,
  then test update and Profiler sync without Proton. The original standalone
  Wine prefix remains separate and unchanged.
- **Out-of-box runtime setup:** The successful test still required the
  diagnostic script to remove Wine placeholder links before the official .NET
  installers could replace them. Winetricks' standard `dotnet48` verb fails
  during its `dotnet40` prerequisite without this step. The script also has to
  switch back to Windows 7 after `dotnet40`; otherwise the .NET 4.8 installer
  silently skips installation under Windows 10. Fix the Wine Mono launch and
  sync failures, or make native .NET setup reliable through an open source
  dependency path. Then retest from a fresh prefix.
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

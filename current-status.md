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
- All 21 patches apply to upstream Wine 11.0 without conflicts. The patched
  Wine source completes a full x86_64/i386 GUI build and private install
  inside the container; the current build reports `wine-11.0-21-g1846379`.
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
  are unchanged, and the same diagnostic call returned 0. On the host it
  connected to the Profiler and completed USB sync. Rig Manager then exited
  with status 3 after its UI constructor could not find Arial. The app's
  `DebugLog.txt` identifies `KemperControlLibrary.Tuner` as the caller. Logs:
  `rig-manager-logs/wine-dotnet-20261011T225843Z-xZ2WIzfk/`.
  `rig-manager-logs/wine-20261011T230230Z-JxWDeqVv/` has the crash.
- After the runner registered an Arial substitute, the standalone Wine clone
  opened Rig Manager, updated it from 4.2.12.1 to 4.3.13.1, completed Profiler
  sync, and exited normally. The updated app also synced on its next launch.
  See `rig-manager-logs/wine-20261011T231135Z-E0fuWGM3/`.

## Remaining work

- **Standalone Wine validation:** The updated app and USB sync work in the
  native .NET clone at 192 DPI. The original standalone prefix remains separate.
- **Out-of-box runtime setup:** The successful test still required the
  diagnostic script to remove Wine placeholder links before the official .NET
  installers could replace them. Winetricks' standard `dotnet48` verb fails
  during its `dotnet40` prerequisite without this step. The script also has to
  switch back to Windows 7 after `dotnet40`; otherwise the .NET 4.8 installer
  silently skips installation under Windows 10. Fix the Wine Mono launch and
  sync failures, or make native .NET setup reliable through an open source
  dependency path. Then retest from a fresh prefix.
- **Upstreamable Wine changes:** WinUSB patch 0003 now discovers interface
  GUIDs from Microsoft OS 2.0 or 1.0 USB descriptors; the Kemper vendor ID and
  GUID are no longer in Wine. The connected Profiler exposes an MS OS 2.0 BOS
  capability with vendor request code 2 and a 178-byte descriptor set. The
  first host run found zero GUIDs because the parser used the USB configuration
  value instead of the descriptor's zero-based configuration index. The next
  run registered the firmware's interface-0 GUID, connected, and completed
  sync (`rig-manager-logs/wine-20261018T151956Z-g0PQFzcH/`). The local
  SetupAPI `SetupGetThreadLogToken`/setter implementation and the
  `WM_PARENTNOTIFY` workaround for `KemperControlLibrary.dll` still need
  suitable upstream forms.
- **Prefix update with native .NET:** Rebuilding Wine updates `wine.inf`, so
  Wine refreshes the existing prefix through `rundll32.exe`. In an isolated
  clone, that helper loaded native 32-bit `mscoree.dll` and entered the CLR
  error-dialog path; this matches the separate RunDLL popup seen before Rig
  Manager started. The runner now uses Wine's built-in `mscoree` only while
  updating the prefix. The clone completed its update with built-in `mscoree`
  in both helper architectures. A host run should confirm the popup is gone;
  a generic Wine-side fix is still needed for out-of-box native .NET prefixes.
- **USB reliability:** A standalone Wine run after the earlier partial start
  found the Profiler but did not advance sync: writes completed while ten reads
  stayed pending. On exit, Wine cancelled all ten reads and released the USB
  interface; the next run after reconnect synced. This does not establish
  whether the device or Wine retained bad state. WineUSB's traces for that run
  landed in `arial-font-query.log`, because the driver started during a registry
  query. The runner now restarts its dedicated Wine server before each app run
  so driver traces land in `launcher.log`; verify whether this also avoids
  future reconnects.
- **Rendering:** At 192 DPI, the lower editor is slow and sometimes shows the
  previous state after an effect or preset switch. Patch 0019 implemented
  Direct2D path arcs and removed the knob flicker in the host run. A later run
  showed a blank rectangle over the rig list (`white.png`). Patch 0020 traced
  the remaining skipped draws. The latest host log
  (`rig-manager-logs/wine-20261018T161211Z-3DJqlBFM/`) identifies 12 skipped
  `DrawImage` calls as the ColorMatrix effect with one bitmap input. Patch 0021
  draws that effect and has a readback test for its color transform and render
  state. The container lacks a graphics device, so this rendering test was
  skipped there. The same run logged 30 skipped `PushLayer`/`PopLayer` pairs
  with small geometric masks, plus 369 empty geometry warnings. The user
  reports that the white area and delayed editor remain consistent with
  rendering order.
  Test patch 0021 on the host, then implement masked layers if the lag remains.
- **Residual logs:** Missing view-preference tables were logged at launch in
  earlier runs that synced. The latest RunDLL screenshot points to prefix
  update instead. An old `Application.ExitInternal` exception has not recurred.

`test-fresh-rig-manager.sh` installs and launches the original MSI; its
`--reuse` mode reruns an installed prefix. `test-direct-dotnet48-rig-manager.sh`
contains the diagnostic native-runtime setup. Both save logs under
`rig-manager-logs/` from the directory where they are started.

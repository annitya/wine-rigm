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
- All 28 patches apply to upstream Wine 11.0 without conflicts. The patched
  Wine source completes a full x86_64/i386 GUI build and private install
  inside the container; the current build reports `wine-11.0-28-g7bf790f`.
  Patches 0022-0027 contain rendering diagnostics and can be removed once the
  compatibility fixes are ready for upstream review. Patch 0028 still has a
  small diagnostic trace marker to remove before upstream review.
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
  whether the device or Wine retained bad state. The same pattern recurred
  after Rig Manager was forcibly stopped: the next run had zero successful
  reads, though writes completed, then dropped the Profiler. Both the failed
  and preceding successful runs had the same early USB control stalls; those
  stalls are not the difference. The failed run exited normally and released
  the interface (`rig-manager-logs/wine-20261018T182510Z-so71H3aL/`). A retry
  without reconnecting again discovered the Profiler, reset both bulk pipes,
  and completed six writes, but none of its ten pending reads received data.
  Reconnecting the Kemper before the next run restored reads and completed sync
  (`wine-20261018T183258Z-BY8zWQ4A/`, `wine-20261018T183333Z-UeYAo972/`).
  Both the failed and successful runs abort ten outstanding reads and release
  interface 0 on normal exit, with no cleanup error visible in the Wine trace.
  Test whether a USB port reset restores sync without unplugging using the
  serial-matched `tools/usb-port-reset.py` probe; do not add an unconditional
  device reset to Wine based on this evidence alone. The
  runner restarts its dedicated Wine server before each app run so driver
  traces land in `launcher.log`.
- **Rendering:** Patches 0019 and 0021 fixed knob flicker and a skipped
  ColorMatrix draw. At 192 DPI, Wine scales Rig Manager's 96 DPI bitmap surface
  to 192 DPI. The generic HALFTONE path took about 27 ms per large editor copy
  on both X11 and Wayland, causing multi-second lag. Patch 0028 adds an exact
  2x 32-bit bilinear path with the same rounding; the latest Wayland run
  (`rig-manager-logs/wine-20261018T172347Z-nVr62ues/`) used it and showed
  roughly 2 ms for a 1920x416 logical copy. The user confirms the GUI is
  faster, but the effect menu strip sometimes disappears, knob right-click
  fails, and text is blurry. The remaining display/input symptoms may be
  driver-specific; compare X11 with patch 0028 before attributing them to
  Wayland. The runner can select `--graphics-driver x11|wayland|auto` and now
  supports a reversible per-executable `--dpi-awareness` override to test
  native DPI drawing without changing Rig Manager's files. An X11 run with
  `--dpi-awareness system` produced sharp text, but `top.png` shows the upper
  library pane blank while the effect strip and editor still draw. The app
  completed USB sync and exited 0 (`rig-manager-logs/wine-20261018T173020Z-mOCmgmoJ/`).
  Per-monitor awareness also left the upper pane blank. Its paint trace
  (`rig-manager-logs/wine-20261018T174030Z-hJ6Fz8uL/`) shows the large upper
  containers being repainted, but only 33 distinct windows painted during the
  run versus about 90 at the same stage of the earlier unaware run.
  The next `+win` run showed Rig Manager reparenting a WinForms tree view after
  setting it to 12x0 pixels; a neighboring pane is also set to 0 height.
  This explains the blank upper area, but not why the app chooses those sizes.
  See `rig-manager-logs/wine-20261018T174350Z-AQrsCCx5/`. Clearing Rig
  Manager's saved Form1 layout in a separate prefix did not restore the upper
  library pane (`rig-manager-logs/wine-20261018T180529Z-xYa7THqe/`). Native
  DPI drawing also brought back white knob flicker, though right-click menus
  worked. The original launcher targets .NET 4.8, calls `EnableVisualStyles`,
  and its app config requests `DpiAwareness=system`; native .NET's installed
  WinForms assembly recognizes that value. The normal X11 trace
  (`rig-manager-logs/wine-20261018T181340Z-evBGSB6K/`) shows no DPI setting
  from Rig Manager itself. A console probe in a separate prefix clone found
  that native .NET rejects Wine Mono's retained `machine.config` before it can
  read the app setting. The native .NET installer had left its own valid
  `machine.config.default` beside that file. Replacing the retained Mono file
  in a disposable clone makes `ConfigurationManager` read `system`; a headless
  Rig Manager launch then sets system DPI awareness without an override.
  A repaired clone at `build/rigm-native-config-test-20261018` restored the
  upper library pane in a host GUI run, but its title
  bar lacked the close button. The user forcibly stopped the app; exit 139
  produced no new backtrace, and USB sync had completed. The saved Form1 state
  was maximized with a slightly negative top/left position. A separate clone
  at `build/rigm-native-window-test-20261018` starts unmaximized at (100,100)
  and restored the X button and upper pane. Its first run did not complete USB
  sync as described above. The native .NET diagnostic installer now repairs
  the retained Mono config. Recheck knob flicker and effect menu painting in
  this repaired prefix with the runner's `--render-trace` option; earlier
  screenshots and paint traces were from prefixes with broken DPI config.
- **Exit crash:** The same `+win` run exited 5 after a page fault in Rig Manager
  during nested WinHTTP data-available/read-complete callbacks. Its
  `C:\backtrace.txt` is preserved in the run log, and the launcher trace was
  copied to the prefix's `C:\` root. Earlier runs exited 0; the trigger and
  relation to the window trace are not established.
- **Residual logs:** Missing view-preference tables were logged at launch in
  earlier runs that synced. The latest RunDLL screenshot points to prefix
  update instead. An old `Application.ExitInternal` exception has not recurred.

`test-fresh-rig-manager.sh` installs and launches the original MSI; its
`--reuse` mode reruns an installed prefix. `test-direct-dotnet48-rig-manager.sh`
contains the diagnostic native-runtime setup. Both save logs under
`rig-manager-logs/` from the directory where they are started.

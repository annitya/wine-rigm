# Wine WinUSB support for Kemper Rig Manager

This repository holds an experimental Wine patch series for unmodified Kemper
Rig Manager. The series was developed on CachyOS Wine commit
`b5f2dc7b5906ef864f83df8fef94c9f539eaad2d` and also applies without
conflicts to upstream Wine 11.0.

The patches are ordered:

1. Register the standard physical USB device interface in `wineusb.sys`.
2. Implement `WinUsb_Initialize`, `WinUsb_QueryDeviceInformation` for
   `DEVICE_SPEED`, and `WinUsb_Free`. A private IOCTL validates the opened PDO;
   speed comes from `libusb_get_device_speed()`.
3. Discover device interface GUIDs from Microsoft OS 2.0 descriptor sets or
   Microsoft OS 1.0 extended properties, and register them on the matching USB
   interface PDO. The GUIDs come from device firmware; Wine has no Kemper
   vendor ID or interface GUID in this patch.
4. Implement `WinUsb_ControlTransfer` through the opened `wineusb.sys` device.
   It forwards raw setup packets and data through an asynchronous private IOCTL
   to libusb, supporting both synchronous and overlapped callers.
5. Implement `WinUsb_QueryInterfaceSettings` using the active libusb
   configuration for the opened interface, including alternate settings.
6. Implement `WinUsb_GetCurrentAlternateSetting` with a synchronous USB
   `GET_INTERFACE` control request for the opened interface.
7. Implement `WinUsb_GetAssociatedInterface` by resolving associated interface
   indexes from the active USB configuration. Associated handles can query
   their own interface descriptors.
8. Read the current alternate setting from Linux sysfs when available. For an
   interface with just one alternate setting, use its descriptor if sysfs is
   unavailable. The USB `GET_INTERFACE` request remains a fallback.
9. Implement `WinUsb_SetCurrentAlternateSetting`. Requests for the active
   setting return immediately. Changing settings claims the interface, uses
   libusb to switch it, and releases the claim when the WinUSB handle is freed.
   On Linux, libusb can detach and later reattach a host driver for that
   interface when a change is necessary.
10. Implement `WinUsb_ResetPipe`. A noncontrol pipe is checked against its
    interface's descriptors and reset with `libusb_clear_halt()`. A host driver
    already owning an interface is left attached. The default control pipe has
    no halt state or data toggle to reset.
11. Implement `WinUsb_ReadPipe` for bulk and interrupt IN endpoints, including
    synchronous and overlapped reads. Pending transfers retain their buffers
    until the driver completes the request. Reads do not detach host drivers.
12. Implement `WinUsb_WritePipe` for bulk and interrupt OUT endpoints with the
    same synchronous and overlapped transfer handling. Zero-length writes are
    submitted to the device. Writes do not detach host drivers.
13. Implement `WinUsb_GetOverlappedResult` using the interface's device handle
    so callers can wait for an overlapped transfer or retrieve its completed
    byte count and status.
14. Implement `WinUsb_AbortPipe` by canceling pending transfers for the target
    interface and endpoint. The existing libusb completion path reports canceled
    transfers to callers.
15. Install the private `wine/wineusb.h` header required by the WinUSB build.
16. Implement `SetupGetThreadLogToken` and `SetupSetThreadLogToken` with
    per-thread storage and tests. This lets the original `connectivity.dll`
    run without the local `SETUPAPX.dll` shim.
17. Limit the child ID in `WM_PARENTNOTIFY` for Rig Manager's editor window
    when its signed conversion would overflow. This is an application-specific
    workaround for the original `KemperControlLibrary.dll`.
18. Apply DPI scaling after the drawing transform for Direct2D axis-aligned
    clips. This is an experimental rendering fix; the editor is still imperfect.
19. Convert Direct2D path arcs to cubic Bézier geometry, including rotated
    ellipses, sweep direction, large arcs, and radii adjustment. Previously
    each arc was rendered as a straight line.
20. Expand Direct2D stub logs with layer mask bounds, effect class and input
    types, and other skipped image details to identify the remaining rendering
    operations used by Rig Manager. This is diagnostic and should be removed
    once those operations are implemented.
21. Draw the Direct2D ColorMatrix effect when its input is a bitmap, using the
    effect's matrix in the pixel shader. Rig Manager uses this path in its editor.
22. Add a dedicated `d2dpaint` trace for Direct2D presentation and Win32 paint
    order. This is diagnostic and should be removed after the redraw issue is
    identified.
23. Extend `d2dpaint` tracing to DXGI surface DC access and large GDI bitmap
    copies, to identify how the editor's bitmap target reaches its window.
    This is diagnostic and should be removed after the redraw issue is found.
24. Correct the diagnostic bitmap-copy trace format.

Patch 17 names Rig Manager's window classes and still needs a generic design
before upstream submission. Patch 3 now uses device-provided descriptors; it
still needs a physical-device validation run before an upstream submission.

## Apply and build

Build standalone upstream Wine inside the development container, where this
project is mounted at `/src`:

```sh
cd /src
./wine-rigm/build-upstream-wine.sh
```

Run the resulting Wine build on the host from the shared project directory:

```sh
cd ~/IdeaProjects/proton-cachyos-rigm
./wine-rigm/run-upstream-wine-rig-manager.sh --install-only
./wine-rigm/run-upstream-wine-rig-manager.sh
```

The build script clones the upstream Wine 11.0 mirror, applies all patches,
installs Wine into a private `build/wine-upstream-11.0-dist/` directory, and
bundles the matching Wine Mono MSI after checking its SHA-256 hash.
When the patch series changes, it applies the new series on a separate local
Wine branch and preserves the earlier build branch.
The runner uses a separate `build/rigm-vanilla-prefix/`, captures logs under
`rig-manager-logs/` in the invocation directory, and never calls Proton.
Wine installs the bundled Mono into the new prefix during initialization;
Rig Manager's MSI checks for a .NET runtime before it installs.
The container needs X11 or Wayland, FreeType, libusb, and both 64-bit and
32-bit MinGW development files to build the GUI and WoW64 support. The build
artifacts remain in the shared `build/` directory; no host compiler is needed.

Wine Mono currently throws `InvalidProgramException` in Rig Manager's mixed
mode `Launch()` method; the app hides this behind a generic repair dialog. A
native .NET diagnostic clones the standalone prefix and leaves the original
untouched. Run the setup in the container and then use the printed clone path
on the host:

```sh
cd /src
./wine-rigm/install-native-dotnet-wine.sh
# On the host, use the clone path printed by the setup script:
cd ~/IdeaProjects/proton-cachyos-rigm
./wine-rigm/run-upstream-wine-rig-manager.sh \
  --prefix build/rigm-vanilla-dotnet-XXXXXXXX --dpi 192
```

The .NET script uses standalone Winetricks and verified official .NET 4.0 and
4.8 offline installers in `build/winetricks-cache/`. The clone path printed by
the script replaces `XXXXXXXX`. This is still a diagnostic dependency path; see
[current-status.md](current-status.md).
The `--dpi 192` option matches the earlier high DPI prefix and persists in the
standalone prefix; omit it on later runs. The runner restarts that prefix's Wine
server before launch to isolate USB driver state and capture USB traces in the
current run log.
If Wine writes a new `C:\backtrace.txt` during the run, the runner also copies
it into that run's log directory.

For rendering comparisons, `--graphics-driver x11|wayland|auto` selects the
Wine display driver. `--dpi-awareness system|permonitor|unaware|auto` overrides
the app's DPI awareness through the Wine prefix registry, without changing its
files. `auto` removes that override. Both settings persist in the prefix.

To apply the patches by hand from a clean checkout of the earlier CachyOS Wine
base commit or upstream Wine 11.0:

```sh
git am /path/to/wine-rigm/patches/*.patch
```

For the WinUSB modules alone, using the configured Wine build tree from this
project:

```sh
make -C /tmp/wine64 -j"$(nproc)" \
  dlls/wineusb.sys/x86_64-windows/wineusb.sys \
  dlls/wineusb.sys/wineusb.so \
  dlls/winusb/x86_64-windows/winusb.dll

cp /tmp/wine64/dlls/wineusb.sys/x86_64-windows/wineusb.sys wineusb-kemper.sys
cp /tmp/wine64/dlls/wineusb.sys/wineusb.so wineusb-kemper.so
cp /tmp/wine64/dlls/winusb/x86_64-windows/winusb.dll winusb-kemper.dll
```

All three binaries must be installed together because the private IOCTLs and
Unix calls span these modules. Build artifacts are intentionally not tracked
by Git.

The earlier fresh-prefix scripts require a complete patched Proton build at
`build/build-rigm-test/dist/` in this checkout or its parent directory. They
use the original Rig Manager MSI and leave its installed DLLs unchanged:

```sh
./test-fresh-rig-manager.sh '/path/to/Rig_Manager_4_2_12_Windows 64-bit.msi'
./test-direct-dotnet48-rig-manager.sh --with-dotnet40 build/rigm-fresh-prefix-XXXXXXXX
```

The second script clones the fresh prefix, installs .NET 4.0 and 4.8 from
verified official installers, then launches Rig Manager. The .NET 4.8 offline
installer must already be in Winetricks' cache, or be passed as its second
argument. These are diagnostic steps, not an out-of-box dependency installer.
`test-fresh-rig-manager.sh --reuse COMPATDATA_DIR` runs an existing installation,
including one updated in the app, and records the executable and DLL hashes.
The fixed 4.2.12 DLL hashes are enforced only for a new MSI installation.
Each run saves logs under `rig-manager-logs/` in the directory from which the
script was started. See [current-status.md](current-status.md) for the latest
verified result and remaining work.

`run-rig-manager.sh` remains as a legacy launcher for an existing prefix and
locally built WinUSB modules; the fresh-prefix scripts are the reproducible
path for the unmodified application.

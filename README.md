# Wine WinUSB support for Kemper Rig Manager

This repository holds an experimental Wine patch series for the USB control
interface used by Kemper Rig Manager 4.2.12.1. It targets the CachyOS Wine
commit `b5f2dc7b5906ef864f83df8fef94c9f539eaad2d` used by Proton-CachyOS.

The patches are ordered:

1. Register the standard physical USB device interface in `wineusb.sys`.
2. Implement `WinUsb_Initialize`, `WinUsb_QueryDeviceInformation` for
   `DEVICE_SPEED`, and `WinUsb_Free`. A private IOCTL validates the opened PDO;
   speed comes from `libusb_get_device_speed()`.
3. Register Rig Manager's expected device interface GUID for the Kemper
   `133e:0004` control interface. This is a **local compatibility workaround**;
   it is separate so the first two patches can be developed for an upstream
   Wine submission without a vendor ID check.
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

The existing `SETUPAPX.dll` shim and patched `connectivity.dll` are not in this
repository. Rig Manager currently needs those preexisting local changes.

## Apply and build

From a clean checkout of the Wine base commit:

```sh
git am /path/to/wine-rigm/patches/*.patch
```

Using the configured Wine build tree from this project:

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

## Run on the host

Place the three binaries beside `run-rig-manager.sh`. The launcher defaults to
`~/.steam/root/compatibilitytools.d/Proton-CachyOS RigManager` and to
`C:\Program Files\Kemper Amps\Rig Manager\Rig Manager.exe`. Point it at Rig
Manager's existing Proton compatdata directory:

```sh
STEAM_COMPAT_DATA_PATH=/path/to/compatdata ./run-rig-manager.sh
```

It stops Wine for that prefix, backs up original modules once as
`*.rigm-original`, replaces the Proton modules and prefix copies, then runs
Rig Manager. Each run creates a unique directory under `rig-manager-logs/` in
the directory where you start the script. That directory contains
`rigmanager-winusb-real.log` for launcher output,
`steam-<SteamGameId>.log` for Proton's Wine trace, and DXVK logs. Earlier run
directories remain available. Pass `--help` for path overrides.

Physical Rig Manager runs confirmed that `WinUsb_Initialize` succeeds,
`DEVICE_SPEED` reports `0x03`, and three synchronous control transfers return
the 18-byte device descriptor plus 9-byte and 365-byte configuration
descriptors. `WinUsb_QueryInterfaceSettings` also succeeds for alternate
setting 0, returning interface 0 with four endpoints.
`WinUsb_GetCurrentAlternateSetting` then sends `GET_INTERFACE` and returns
alternate setting 0. `WinUsb_GetAssociatedInterface(0)` resolves interface 1,
and `WinUsb_QueryInterfaceSettings` returns its descriptor. A `GET_INTERFACE`
request for interface 1 fails during libusb submission with an I/O error.
Patch 8 reads the current setting from sysfs for interfaces 0 through 5.
Rig Manager then retrieves four string descriptors and calls
`WinUsb_SetCurrentAlternateSetting`, which aborted as a stub. Patch 9 builds,
but needs a new run with the Kemper attached to verify the requested setting
and identify the next call.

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
Rig Manager then retrieves four string descriptors and requests alternate
setting 1 on interface 1 twice. Patch 9 rejects both requests because that
setting is absent from the active configuration. Interface 1 reports itself
as a USB Audio Control interface. Rig Manager continues and reaches
`WinUsb_ResetPipe`, which was the next stub. Patch 10 successfully resets
endpoint `0x82` on control interface 0. Rig Manager immediately calls
`WinUsb_ReadPipe`, which aborted as a stub; it later calls the still unimplemented
`WinUsb_AbortPipe`. Patch 11 submits ten overlapped 512-byte reads from
endpoint `0x82`. They remain pending while Rig Manager resets endpoint `0x02`
and calls `WinUsb_WritePipe`, which was still a stub and caused an unhandled
exception. Patch 12 successfully sends four synchronous writes of 54, 42, 53,
and 8 bytes. One pending read then completes with 230 bytes, after which Rig
Manager calls `WinUsb_GetOverlappedResult`. Patch 13 implements that call and
was verified in a Kemper run: 4,639 reads returned results and 790 writes
completed. Rig Manager then called the unimplemented `WinUsb_AbortPipe` during
shutdown. Patch 14 implements that call and needs another run with the Kemper
attached.

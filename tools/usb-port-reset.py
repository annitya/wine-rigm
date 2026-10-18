#!/usr/bin/env python3
"""Probe or reset one USB device by vendor ID, product ID, and serial number.

This is a diagnostic for devices whose bulk transfers stop responding after
an application exits. Close the application before requesting a port reset.
"""

import argparse
import ctypes
import ctypes.util
import sys


class DeviceDescriptor(ctypes.Structure):
    _fields_ = [
        ("bLength", ctypes.c_uint8),
        ("bDescriptorType", ctypes.c_uint8),
        ("bcdUSB", ctypes.c_uint16),
        ("bDeviceClass", ctypes.c_uint8),
        ("bDeviceSubClass", ctypes.c_uint8),
        ("bDeviceProtocol", ctypes.c_uint8),
        ("bMaxPacketSize0", ctypes.c_uint8),
        ("idVendor", ctypes.c_uint16),
        ("idProduct", ctypes.c_uint16),
        ("bcdDevice", ctypes.c_uint16),
        ("iManufacturer", ctypes.c_uint8),
        ("iProduct", ctypes.c_uint8),
        ("iSerialNumber", ctypes.c_uint8),
        ("bNumConfigurations", ctypes.c_uint8),
    ]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vendor", type=lambda value: int(value, 16), help="USB vendor ID in hex")
    parser.add_argument("product", type=lambda value: int(value, 16), help="USB product ID in hex")
    parser.add_argument("serial", help="exact USB serial number")
    parser.add_argument("--reset", action="store_true", help="perform a USB port reset")
    args = parser.parse_args()
    if not (0 <= args.vendor <= 0xffff and 0 <= args.product <= 0xffff):
        parser.error("vendor and product IDs must each be four hex digits or less")

    library = ctypes.util.find_library("usb-1.0")
    if not library:
        parser.error("libusb-1.0 is not installed")
    usb = ctypes.CDLL(library)
    device_list_type = ctypes.POINTER(ctypes.c_void_p)
    usb.libusb_init.argtypes = [ctypes.POINTER(ctypes.c_void_p)]
    usb.libusb_init.restype = ctypes.c_int
    usb.libusb_exit.argtypes = [ctypes.c_void_p]
    usb.libusb_get_device_list.argtypes = [ctypes.c_void_p, ctypes.POINTER(device_list_type)]
    usb.libusb_get_device_list.restype = ctypes.c_ssize_t
    usb.libusb_free_device_list.argtypes = [device_list_type, ctypes.c_int]
    usb.libusb_get_device_descriptor.argtypes = [ctypes.c_void_p, ctypes.POINTER(DeviceDescriptor)]
    usb.libusb_get_device_descriptor.restype = ctypes.c_int
    usb.libusb_open.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_void_p)]
    usb.libusb_open.restype = ctypes.c_int
    usb.libusb_close.argtypes = [ctypes.c_void_p]
    usb.libusb_get_string_descriptor_ascii.argtypes = [
        ctypes.c_void_p, ctypes.c_uint8, ctypes.POINTER(ctypes.c_uint8), ctypes.c_int
    ]
    usb.libusb_get_string_descriptor_ascii.restype = ctypes.c_int
    usb.libusb_reset_device.argtypes = [ctypes.c_void_p]
    usb.libusb_reset_device.restype = ctypes.c_int
    usb.libusb_error_name.argtypes = [ctypes.c_int]
    usb.libusb_error_name.restype = ctypes.c_char_p

    def error_name(result):
        return usb.libusb_error_name(result).decode("ascii", "replace")

    context = ctypes.c_void_p()
    result = usb.libusb_init(ctypes.byref(context))
    if result < 0:
        raise RuntimeError(f"libusb_init: {error_name(result)}")
    try:
        devices = device_list_type()
        count = usb.libusb_get_device_list(context, ctypes.byref(devices))
        if count < 0:
            raise RuntimeError(f"libusb_get_device_list: {error_name(count)}")
        matches = []
        try:
            for index in range(count):
                descriptor = DeviceDescriptor()
                if usb.libusb_get_device_descriptor(devices[index], ctypes.byref(descriptor)) < 0:
                    continue
                if (descriptor.idVendor, descriptor.idProduct) != (args.vendor, args.product):
                    continue
                handle = ctypes.c_void_p()
                result = usb.libusb_open(devices[index], ctypes.byref(handle))
                if result < 0:
                    raise RuntimeError(f"libusb_open: {error_name(result)}")
                if not descriptor.iSerialNumber:
                    usb.libusb_close(handle)
                    continue
                buffer = (ctypes.c_uint8 * 256)()
                length = usb.libusb_get_string_descriptor_ascii(
                    handle, descriptor.iSerialNumber, buffer, len(buffer)
                )
                if length < 0:
                    usb.libusb_close(handle)
                    raise RuntimeError(f"read serial: {error_name(length)}")
                serial = bytes(buffer[:length]).decode("ascii", "replace")
                if serial == args.serial:
                    matches.append(handle)
                else:
                    usb.libusb_close(handle)
        finally:
            usb.libusb_free_device_list(devices, 1)

        try:
            if len(matches) != 1:
                raise RuntimeError(f"expected one matching USB device, found {len(matches)}")
            print(f"Matched USB device {args.vendor:04x}:{args.product:04x}, serial {args.serial}")
            if args.reset:
                result = usb.libusb_reset_device(matches[0])
                if result == -5:  # LIBUSB_ERROR_NOT_FOUND: re-enumeration is required.
                    print("Port reset triggered device re-enumeration; wait for it before restarting the app.")
                elif result < 0:
                    raise RuntimeError(f"libusb_reset_device: {error_name(result)}")
                else:
                    print("USB port reset completed.")
        finally:
            for handle in matches:
                usb.libusb_close(handle)
    finally:
        usb.libusb_exit(context)


if __name__ == "__main__":
    try:
        main()
    except RuntimeError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        sys.exit(1)

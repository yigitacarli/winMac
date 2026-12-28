// MIT License
// Copyright (c) 2021-2026 LinearMouse
//
// Adapted from PointerKit/PointerDeviceManager.swift, PointerDevice.swift and
// Extensions/IOHIDServiceClient+Service.swift at 984333200f1c868638a72e83ff186bb56b5aa8ec.
// Full notice: LICENSES/LinearMouse-MIT.txt. Only enumeration/static metadata
// is retained; no input-report, vendor, or event injection machinery is imported.

import Foundation
import IOKit
import IOKit.hid

enum PointerKitMouseDiscovery {
    // Adapted verbatim in structure from PointerDeviceManager.ObservationMatches.
    static var mouseOrPointerMatches: CFArray {
        let usageMouse = [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Mouse
        ] as CFDictionary

        let usagePointer = [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Pointer
        ] as CFDictionary

        return [usageMouse, usagePointer] as CFArray
    }

    // Upstream PointerDeviceTransportName values. No product/vendor matching.
    static func externalTransport(_ transport: String) -> Bool {
        let value = transport.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["usb", "bluetooth", "bluetooth low energy"].contains(value)
    }

    // Adapted registry traversal: create a read-only IOHIDDevice from the
    // matching service or its HID-device ancestor; never open the device.
    static func device(for registryID: UInt64) -> IOHIDDevice? {
        guard registryID != 0, let matching = IORegistryEntryIDMatching(registryID) else { return nil }
        var service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { if service != 0 { IOObjectRelease(service) } }
        if IOObjectConformsTo(service, "IOHIDDevice") != 0 {
            return IOHIDDeviceCreate(kCFAllocatorDefault, service)
        }
        var iter = io_iterator_t()
        guard IORegistryEntryCreateIterator(service, "IOService",
            IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents), &iter) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iter) }
        while true {
            IOObjectRelease(service)
            service = IOIteratorNext(iter)
            guard service != 0 else { return nil }
            if IOObjectConformsTo(service, "IOHIDDevice") != 0 {
                return IOHIDDeviceCreate(kCFAllocatorDefault, service)
            }
        }
    }

    /// Static parent/device properties preferred to service properties (as
    /// PointerDevice.getStaticProperty does). Primary collection usage below is
    /// intentionally taken from the service first, not the aggregate device.
    static func staticProperty<T>(_ key: String, device: IOHIDDevice?,
                                  serviceProperty: (String) -> Any?) -> T? {
        if let value = device.flatMap({ IOHIDDeviceGetProperty($0, key as CFString) }) as? T {
            return value
        }
        return serviceProperty(key) as? T
    }
}

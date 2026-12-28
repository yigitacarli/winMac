import CoreGraphics
import CoreFoundation
import Foundation
import Darwin

/// Private event-copy APIs also used by LinearMouse. Source inspection is
/// read-only; optional direction reversal changes only the verified attached
/// in-flight scroll event, never a hardware setting or unrelated event.
/// See https://github.com/linearmouse/linearmouse/blob/main/LinearMouse/Device/DeviceManager.swift
enum ScrollHIDSender {
    private typealias CopyEvent = @convention(c) (CGEvent) -> Unmanaged<CFTypeRef>?
    private typealias GetSender = @convention(c) (CFTypeRef) -> UInt64
    private typealias GetType = @convention(c) (CFTypeRef) -> UInt32
    private typealias GetFloat = @convention(c) (CFTypeRef, UInt32) -> Double
    private typealias SetFloat = @convention(c) (CFTypeRef, UInt32, Double) -> Void

    private static let functions: (CopyEvent, GetSender)? = {
        guard let graphics = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let hid = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let copy = dlsym(graphics, "CGEventCopyIOHIDEvent"),
              let sender = dlsym(hid, "IOHIDEventGetSenderID") else { return nil }
        return (unsafeBitCast(copy, to: CopyEvent.self), unsafeBitCast(sender, to: GetSender.self))
    }()

    // Upstream ScrollWheelEventView mutates the attached scroll event's
    // vertical field as well as Quartz's line/fixed/point fields. The copy
    // is an in-flight event, never a hardware service property.
    private static let scrollFunctions: (GetType, GetFloat, SetFloat)? = {
        guard let hid = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let type = dlsym(hid, "IOHIDEventGetType"),
              let get = dlsym(hid, "IOHIDEventGetFloatValue"),
              let set = dlsym(hid, "IOHIDEventSetFloatValue") else { return nil }
        return (unsafeBitCast(type, to: GetType.self), unsafeBitCast(get, to: GetFloat.self),
                unsafeBitCast(set, to: SetFloat.self))
    }()

    static func prepareVerticalHIDReversal(_ event: CGEvent, verifiedSender: UInt64) -> (() -> Void)? {
        return prepareVerticalHIDScale(event, verifiedSender: verifiedSender, factor: -1)
    }

    static func prepareVerticalHIDScale(_ event: CGEvent, verifiedSender: UInt64, factor: Double) -> (() -> Void)? {
        guard factor.isFinite, factor != 0, let (copy, sender) = functions, let (type, get, set) = scrollFunctions,
              let hid = copy(event)?.takeRetainedValue(),
              sender(hid) == verifiedSender, type(hid) == 6 else { return nil }
        // LinearMouse-Bridging-Header.h: kIOHIDEventTypeScroll=6,
        // kIOHIDEventFieldScrollY=(type<<16)|1.
        let field: UInt32 = (6 << 16) | 1
        let value = get(hid, field)
        guard value.isFinite, value != 0, (value * factor).isFinite else { return nil }
        // Capture original attached value before Quartz field setters. If
        // they also change its HID representation, the final value is still the
        // exact scaled original, never a second inversion or scale.
        return { set(hid, field, value * factor) }
    }

    static var isAvailable: Bool { functions != nil }

    static func senderID(for event: CGEvent) -> UInt64? {
        guard let (copy, sender) = functions else { return nil }
        return resolve(event, copy: { copy($0)?.takeRetainedValue() }, sender: sender)
    }

    static func resolve(_ event: CGEvent, copy: (CGEvent) -> CFTypeRef?,
                        sender: (CFTypeRef) -> UInt64) -> UInt64? {
        guard let hidEvent = copy(event) else { return nil }
        let id = sender(hidEvent)
        return id == 0 ? nil : id
    }
}

/// MIT License, Copyright (c) 2021-2026 LinearMouse.
/// Narrow service identity adaptation from
/// Modules/PointerKit/Sources/PointerKit/PointerDeviceManager.swift
/// (pointerDeviceFromIOHIDEvent) at 984333200f1c868638a72e83ff186bb56b5aa8ec.
/// The worker owns a separate read-only event-system client; the main
/// inventory's independent external-mouse classification is still required.
final class ScrollHIDServiceResolver {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias Lookup = @convention(c) (AnyObject, UInt64) -> Unmanaged<AnyObject>?
    private typealias RegistryID = @convention(c) (AnyObject) -> Unmanaged<CFTypeRef>?

    private static let functions: (Create, Lookup, RegistryID)? = {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let create = dlsym(h, "IOHIDEventSystemClientCreate"),
              let lookup = dlsym(h, "IOHIDEventSystemClientCopyServiceForRegistryID"),
              let registry = dlsym(h, "IOHIDServiceClientGetRegistryID") else { return nil }
        return (unsafeBitCast(create, to: Create.self), unsafeBitCast(lookup, to: Lookup.self),
                unsafeBitCast(registry, to: RegistryID.self))
    }()

    private var client: AnyObject?
    static var isAvailable: Bool { functions != nil }

    func senderID(for event: CGEvent) -> UInt64? {
        guard let id = ScrollHIDSender.senderID(for: event),
              let (create, lookup, registry) = Self.functions else { return nil }
        if client == nil { client = create(kCFAllocatorDefault)?.takeRetainedValue() }
        guard let client, let service = lookup(client, id)?.takeRetainedValue(),
              let actual = (registry(service)?.takeUnretainedValue() as? NSNumber)?.uint64Value,
              actual == id else {
            self.client = nil
            return nil
        }
        return actual
    }
}

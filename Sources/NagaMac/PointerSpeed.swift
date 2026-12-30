import Foundation
import IOKit.hid
import IOKit.hidsystem
import NagaCore

/// Pointer and scroll speed that macOS applies to this mouse only. Other mice and the trackpad keep their own.
struct PointerSpeed: Codable, Equatable {
    var ownScrollSpeed = false
    var scrollSpeed = 0.3125
    var ownPointerSpeed = false
    var pointerSpeed = 0.6875
    var linearPointer = false

    private static func systemValue(_ key: String, fallback: Double) -> Double {
        (CFPreferencesCopyAppValue(key as CFString, kCFPreferencesAnyApplication) as? NSNumber)?.doubleValue ?? fallback
    }
    static var systemScroll: Double { systemValue("com.apple.scrollwheel.scaling", fallback: 0.3125) }
    static var systemPointer: Double { systemValue("com.apple.mouse.scaling", fallback: 0.6875) }

    /// Returns false when macOS didn't keep the values. Does nothing without a port.
    @discardableResult func apply(to port: MousePort?) -> Bool {
        guard let port else { return true }
        return apply { vendor, product, location in
            vendor == RazerDevices.usbVendor && MouseModel.usb(product) == port.model && location == port.location
        }
    }

    @discardableResult func apply(onBluetooth model: MouseModel) -> Bool {
        apply { vendor, product, _ in vendor == RazerDevices.bluetoothVendor && MouseModel.bluetooth(product) == model }
    }

    private func apply(where matches: (_ vendor: Int, _ product: Int, _ location: Int?) -> Bool) -> Bool {
        let scroll = Int((ownScrollSpeed ? scrollSpeed : Self.systemScroll) * 65536)
        let pointer = ownPointerSpeed && linearPointer ? -65536 : Int((ownPointerSpeed ? pointerSpeed : Self.systemPointer) * 65536)
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        var ok = true
        for service in IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? [] {
            func number(_ key: String) -> Int? { (IOHIDServiceClientCopyProperty(service, key as CFString) as? NSNumber)?.intValue }
            guard let vendor = number(kIOHIDVendorIDKey), let product = number(kIOHIDProductIDKey), matches(vendor, product, number(kIOHIDLocationIDKey)),
                  IOHIDServiceClientConformsTo(service, 1, 2) != 0 else { continue }
            for (key, value) in [("HIDMouseScrollAcceleration", scroll), ("HIDMouseAcceleration", pointer)] where number(key) != value {
                IOHIDServiceClientSetProperty(service, key as CFString, value as CFNumber)
                if number(key) != value { ok = false }
            }
        }
        return ok
    }
}

/// Calls back shortly after a Razer mouse is plugged in, unplugged or switched between cable, dongle and Bluetooth.
final class DeviceWatcher {
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    private var pending: DispatchWorkItem?
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        IOHIDManagerSetDeviceMatchingMultiple(manager, [[kIOHIDVendorIDKey: RazerDevices.usbVendor], [kIOHIDVendorIDKey: RazerDevices.bluetoothVendor]] as CFArray)
        let callback: IOHIDDeviceCallback = { context, _, _, _ in
            Unmanaged<DeviceWatcher>.fromOpaque(context!).takeUnretainedValue().changed()
        }
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, callback, me)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, callback, me)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    private func changed() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onChange() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}

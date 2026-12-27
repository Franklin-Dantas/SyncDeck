import Foundation
import IOKit.hid

struct RGB: Equatable, Codable {
    var r: UInt8, g: UInt8, b: UInt8
    static let black = RGB(r: 0, g: 0, b: 0)
}

/// HID++ 2.0 over a wired Logitech device. Must be created and used on a single run-loop thread.
final class HIDPPDevice {
    private let device: IOHIDDevice
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private var lastReport: [UInt8] = []
    private(set) var failed = false

    init?(_ device: IOHIDDevice) {
        self.device = device
        // Shared open: seizing would take the keyboard away from macOS.
        guard IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            buffer.deallocate()
            return nil
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 64, { context, _, _, _, _, report, length in
            guard let context, length > 4, (0x10...0x12).contains(report[0]) else { return }
            Unmanaged<HIDPPDevice>.fromOpaque(context).takeUnretainedValue().lastReport =
                Array(UnsafeBufferPointer(start: report, count: length))
        }, context)
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
    }

    func close() {
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 64, nil, nil)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        buffer.deallocate()
    }

    func send(_ feature: UInt8, _ function: UInt8, _ params: [UInt8], veryLong: Bool = false) {
        let size = veryLong ? 64 : 20
        var report: [UInt8] = [veryLong ? 0x12 : 0x11, 0xff, feature, function << 4 | 0x0a] + params
        report += Array(repeating: 0, count: size - report.count)
        if IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(report[0]), report, size) != kIOReturnSuccess {
            failed = true
        }
    }

    func request(_ feature: UInt8, _ function: UInt8, _ params: [UInt8]) -> [UInt8]? {
        lastReport = []
        send(feature, function, params)
        let deadline = Date().addingTimeInterval(0.5)
        while !failed, Date() < deadline {
            CFRunLoopRunInMode(.defaultMode, 0.01, true)
            guard lastReport.count > 4 else { continue }
            if lastReport[2] == feature, lastReport[3] == function << 4 | 0x0a { return Array(lastReport[4...]) }
            if lastReport[2] == 0xff || lastReport[2] == 0x8f { return nil }
        }
        return nil
    }

    func featureIndex(_ id: UInt16) -> UInt8? {
        guard let index = request(0, 0, [UInt8(id >> 8), UInt8(id & 0xff)])?.first, index != 0 else { return nil }
        return index
    }
}

struct LED: Hashable, Codable {
    let group: UInt8
    let id: UInt8
}

/// Feature 0x8080 (per-key lighting).
final class Keyboard {
    let hid: HIDPPDevice
    private let feature: UInt8
    private var sent: [LED: RGB] = [:]

    init?(_ hid: HIDPPDevice) {
        guard let feature = hid.featureIndex(0x8080) else { return nil }
        self.hid = hid
        self.feature = feature
    }

    func snapshot() -> [LED: RGB] {
        var result: [LED: RGB] = [:]
        for group: UInt8 in [0x01, 0x10, 0x40] {
            var cursor: UInt8 = 0
            // Each page returns LEDs whose id is greater than the cursor.
            while let page = hid.request(feature, 2, [0, group, 0, cursor]), page.count > 7 {
                var highest = cursor
                for i in stride(from: 4, to: page.count - 3, by: 4) where page[i] > cursor {
                    result[LED(group: group, id: page[i])] = RGB(r: page[i + 1], g: page[i + 2], b: page[i + 3])
                    highest = max(highest, page[i])
                }
                if highest == cursor { break }
                cursor = highest
            }
        }
        return result
    }

    func set(_ colors: [LED: RGB]) {
        let changed = colors.filter { sent[$0.key] != $0.value }
        guard !changed.isEmpty else { return }
        for (group, entries) in Dictionary(grouping: changed, by: { $0.key.group }) {
            for start in stride(from: 0, to: entries.count, by: 14) {
                let chunk = entries[start..<min(start + 14, entries.count)]
                hid.send(feature, 3, [0, group, 0, UInt8(chunk.count)]
                    + chunk.flatMap { [$0.key.id, $0.value.r, $0.value.g, $0.value.b] }, veryLong: true)
            }
        }
        hid.send(feature, 5, [])
        sent.merge(changed) { $1 }
    }
}

/// Feature 0x8070 (zone lighting): zone 0 = DPI bars, zone 1 = logo.
final class Mouse {
    static let zones: [UInt8] = [0, 1]
    let hid: HIDPPDevice
    private let feature: UInt8
    private var sent: [UInt8: RGB] = [:]

    init?(_ hid: HIDPPDevice) {
        guard let feature = hid.featureIndex(0x8070) else { return nil }
        self.hid = hid
        self.feature = feature
    }

    /// Raw effect state per zone, in the same layout that `restore` writes back.
    func snapshot() -> [[UInt8]] {
        Self.zones.compactMap { hid.request(feature, 0xe, [$0]).map { Array($0.prefix(12)) } }
    }

    func restore(_ state: [[UInt8]]) {
        // 12 bytes only: the byte after them is the "persist" flag and must stay 0 to never write flash.
        for zone in state { hid.send(feature, 3, Array(zone.prefix(12))) }
        sent = [:]
    }

    func set(zone: UInt8, _ color: RGB) {
        guard sent[zone] != color else { return }
        hid.send(feature, 3, [zone, 1, color.r, color.g, color.b])
        sent[zone] = color
    }
}

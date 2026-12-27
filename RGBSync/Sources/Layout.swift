import Foundation

struct Key {
    let led: LED
    /// Normalised centre on the keyboard, 0...1 on both axes.
    let x: Double, y: Double
}

enum Layout {
    static let keys: [Key] = build()

    /// Tenkeyless layout, ids are USB HID usages. The ABNT/ISO extra keys are included; absent LEDs are ignored.
    private static func build() -> [Key] {
        let width = 18.25, height = 6.25
        var keys: [Key] = []
        func add(_ id: UInt8, _ x: Double, _ y: Double, _ w: Double = 1) {
            keys.append(Key(led: LED(group: 1, id: id), x: (x + w / 2) / width, y: (y + 0.5) / height))
        }
        func row(_ y: Double, _ x: Double, _ ids: [UInt8]) {
            for (i, id) in ids.enumerated() { add(id, x + Double(i), y) }
        }
        add(0x29, 0, 0)
        row(0, 2, [0x3a, 0x3b, 0x3c, 0x3d])
        row(0, 6.5, [0x3e, 0x3f, 0x40, 0x41])
        row(0, 11, [0x42, 0x43, 0x44, 0x45])
        row(0, 15.25, [0x46, 0x47, 0x48])

        row(1.25, 0, [0x35, 0x1e, 0x1f, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2d, 0x2e])
        add(0x2a, 13, 1.25, 2)
        row(1.25, 15.25, [0x49, 0x4a, 0x4b])

        add(0x2b, 0, 2.25, 1.5)
        row(2.25, 1.5, [0x14, 0x1a, 0x08, 0x15, 0x17, 0x1c, 0x18, 0x0c, 0x12, 0x13, 0x2f, 0x30])
        add(0x31, 13.5, 2.25, 1.5)
        row(2.25, 15.25, [0x4c, 0x4d, 0x4e])

        add(0x39, 0, 3.25, 1.75)
        row(3.25, 1.75, [0x04, 0x16, 0x07, 0x09, 0x0a, 0x0b, 0x0d, 0x0e, 0x0f, 0x33, 0x34])
        add(0x32, 12.75, 3.25)
        add(0x28, 12.75, 3.25, 2.25)

        add(0xe1, 0, 4.25, 2.25)
        add(0x64, 1.25, 4.25)
        row(4.25, 2.25, [0x1d, 0x1b, 0x06, 0x19, 0x05, 0x11, 0x10, 0x36, 0x37, 0x38])
        add(0x87, 12.25, 4.25)
        add(0xe5, 12.25, 4.25, 2.75)
        add(0x52, 16.25, 4.25)

        for (i, id) in ([0xe0, 0xe3, 0xe2] as [UInt8]).enumerated() { add(id, Double(i) * 1.25, 5.25, 1.25) }
        add(0x2c, 3.75, 5.25, 6.25)
        for (i, id) in ([0xe6, 0xe7, 0x65, 0xe4] as [UInt8]).enumerated() { add(id, 10 + Double(i) * 1.25, 5.25, 1.25) }
        row(5.25, 15.25, [0x50, 0x51, 0x4f])

        for id: UInt8 in [1, 2] { keys.append(Key(led: LED(group: 0x10, id: id), x: 0.05, y: 0)) }
        for id: UInt8 in 1...5 { keys.append(Key(led: LED(group: 0x40, id: id), x: 0.85, y: 0)) }
        return keys
    }
}

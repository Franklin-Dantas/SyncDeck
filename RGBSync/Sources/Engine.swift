import Foundation
import IOKit.hid

struct Backup: Codable {
    var keys: [LED: RGB]?
    var mouse: [[UInt8]]?

    /// Kept on disk while syncing so the original colours survive a crash.
    static let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("RGBSync/backup.json")

    static func load() -> Backup? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Backup.self, from: $0) } }

    func save() {
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: Self.url, options: .atomic)
    }
}

/// Owns the devices and the render loop on one dedicated thread.
final class Engine {
    struct Settings { var brightness = 1.0; var gameEffects = false }
    struct Status { var keyboard = false, mouse = false, fps = 0; var state = GameDetector.State.none }

    private let lock = NSLock()
    private var _settings = Settings(), _status = Status(), stopping = false
    var settings: Settings { get { lock.withLock { _settings } } set { lock.withLock { _settings = newValue } } }
    var status: Status { lock.withLock { _status } }

    private let capture = ScreenCapture()
    private var finished: DispatchSemaphore?
    private var keyboard: Keyboard?, mouse: Mouse?
    private var backup = Backup()

    private static let interval = 1.0 / 25
    private static let rescanSeconds = 3.0
    private static let vendor = 0x46d
    /// product id and vendor usage page of the interface that speaks HID++
    private static let keyboardMatch = (0xc339, 0xff43), mouseMatch = (0xc08b, 0xff00)

    var isRunning: Bool { finished != nil }

    func start() {
        guard finished == nil else { return }
        lock.withLock { stopping = false }
        let done = DispatchSemaphore(value: 0)
        finished = done
        capture.start()
        Thread { [self] in loop(); done.signal() }.start()
    }

    /// Blocks until the original colours have been written back.
    func stop() {
        guard let finished else { return }
        lock.withLock { stopping = true }
        _ = finished.wait(timeout: .now() + 4)
        self.finished = nil
        capture.stop()
    }

    private func loop() {
        backup = Backup.load() ?? Backup()
        var renderer = Renderer(), nextScan = 0.0, frames = 0, fpsStart = ProcessInfo.processInfo.systemUptime
        while !lock.withLock({ stopping }) {
            autoreleasepool {
                let now = ProcessInfo.processInfo.systemUptime
                dropFailed()
                if now >= nextScan {
                    if keyboard == nil || mouse == nil { connect() }
                    nextScan = now + Self.rescanSeconds
                }
                if let frame = capture.frame {
                    let settings = settings
                    renderer.brightness = settings.brightness
                    let out = renderer.render(frame, now: now, gameEffects: settings.gameEffects)
                    keyboard?.set(out.keys)
                    for zone in Mouse.zones { mouse?.set(zone: zone, out.mouse[Int(zone)]) }
                    frames += 1
                }
                if now - fpsStart >= 1 {
                    let status = Status(keyboard: keyboard != nil, mouse: mouse != nil, fps: frames, state: renderer.state)
                    lock.withLock { _status = status }
                    frames = 0
                    fpsStart = now
                }
                // Also drains the acknowledgements the devices send back.
                let left = Self.interval - (ProcessInfo.processInfo.systemUptime - now)
                CFRunLoopRunInMode(.defaultMode, max(0.001, left), false)
                let rest = Self.interval - (ProcessInfo.processInfo.systemUptime - now)
                if rest > 0 { Thread.sleep(forTimeInterval: rest) }
            }
        }
        if let keys = backup.keys { keyboard?.set(keys) }
        if let zones = backup.mouse { mouse?.restore(zones) }
        let restored = (backup.keys == nil || keyboard?.hid.failed == false) && (backup.mouse == nil || mouse?.hid.failed == false)
        if restored { try? FileManager.default.removeItem(at: Backup.url) }
        keyboard?.hid.close()
        mouse?.hid.close()
        keyboard = nil
        mouse = nil
        lock.withLock { _status = Status() }
    }

    private func dropFailed() {
        if let k = keyboard, k.hid.failed { k.hid.close(); keyboard = nil }
        if let m = mouse, m.hid.failed { m.hid.close(); mouse = nil }
    }

    private func connect() {
        if keyboard == nil, let hid = Self.open(Self.keyboardMatch) {
            keyboard = Keyboard(hid)
            if keyboard == nil { hid.close() }
        }
        if mouse == nil, let hid = Self.open(Self.mouseMatch) {
            mouse = Mouse(hid)
            if mouse == nil { hid.close() }
        }
        // An existing backup holds the real originals; what is on the device now may be ours.
        if backup.keys == nil, let keys = keyboard?.snapshot(), !keys.isEmpty { backup.keys = keys; backup.save() }
        if backup.mouse == nil, let zones = mouse?.snapshot(), zones.count == Mouse.zones.count { backup.mouse = zones; backup.save() }
    }

    static func open(_ match: (product: Int, usagePage: Int)) -> HIDPPDevice? {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: vendor, kIOHIDProductIDKey: match.product,
            kIOHIDDeviceUsagePairsKey: [[kIOHIDDeviceUsagePageKey: match.usagePage]],
        ] as CFDictionary)
        return (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.first.flatMap(HIDPPDevice.init)
    }

    /// Current colours as reported by the hardware, for diagnostics.
    static func readDevices() -> Backup {
        var result = Backup()
        if let hid = open(keyboardMatch) { result.keys = Keyboard(hid)?.snapshot(); hid.close() }
        if let hid = open(mouseMatch) { result.mouse = Mouse(hid)?.snapshot(); hid.close() }
        return result
    }
}

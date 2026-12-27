import AppKit
import IOKit.hid

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum GameMode: Int, CaseIterable {
        case automatic, always, off
        var title: String {
            switch self {
            case .automatic: "Só com o Minecraft em foco"
            case .always: "Sempre"
            case .off: "Desligados"
            }
        }
    }

    private let engine = Engine()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let defaults = UserDefaults.standard
    private var signals: [DispatchSourceSignal] = []

    private var gameMode: GameMode {
        get { GameMode(rawValue: defaults.integer(forKey: "gameMode")) ?? .automatic }
        set { defaults.set(newValue.rawValue, forKey: "gameMode"); applySettings() }
    }
    private var brightness: Double {
        get { defaults.object(forKey: "brightness") as? Double ?? 1 }
        set { defaults.set(newValue, forKey: "brightness"); applySettings() }
    }

    func applicationDidFinishLaunching(_: Notification) {
        item.button?.image = NSImage(systemSymbolName: "lightspectrum.horizontal", accessibilityDescription: "RGBSync")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.applySettings()
        }
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }
        applySettings()
        engine.start()
    }

    func applicationWillTerminate(_: Notification) { engine.stop() }

    private func applySettings() {
        let effects = switch gameMode {
        case .automatic: Self.minecraftIsFrontmost()
        case .always: true
        case .off: false
        }
        engine.settings = Engine.Settings(brightness: brightness, gameEffects: effects)
    }

    /// Java Edition runs under a bare "java" process.
    private static func minecraftIsFrontmost() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        let name = (app.localizedName ?? "").lowercased()
        return name.contains("minecraft") || name == "java" || app.executableURL?.lastPathComponent == "java"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let status = engine.status
        func info(_ text: String) { menu.addItem(withTitle: text, action: nil, keyEquivalent: "") }
        if engine.isRunning {
            info("Teclado: \(status.keyboard ? "conectado" : "não encontrado")")
            info("Mouse: \(status.mouse ? "conectado" : "não encontrado")")
            if !CGPreflightScreenCaptureAccess() { info("⚠️ Falta permissão de Gravação de Tela") }
            if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted { info("⚠️ Falta permissão de Monitoramento de Entrada") }
        }
        menu.addItem(.separator())
        let toggle = menu.addItem(withTitle: "Sincronizar com a tela", action: #selector(toggleSync), keyEquivalent: "")
        toggle.target = self
        toggle.state = engine.isRunning ? .on : .off

        let effects = NSMenu()
        for mode in GameMode.allCases {
            let entry = effects.addItem(withTitle: mode.title, action: #selector(pickMode(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = mode.rawValue
            entry.state = mode == gameMode ? .on : .off
        }
        menu.addItem(withTitle: "Efeitos do Minecraft", action: nil, keyEquivalent: "").submenu = effects

        let levels = NSMenu()
        for percent in [25, 50, 75, 100] {
            let entry = levels.addItem(withTitle: "\(percent)%", action: #selector(pickBrightness(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = percent
            entry.state = Int((brightness * 100).rounded()) == percent ? .on : .off
        }
        menu.addItem(withTitle: "Brilho", action: nil, keyEquivalent: "").submenu = levels
        menu.addItem(.separator())
        menu.addItem(withTitle: "Sair", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func toggleSync() { engine.isRunning ? engine.stop() : engine.start() }
    @objc private func pickMode(_ sender: NSMenuItem) { gameMode = GameMode(rawValue: sender.tag) ?? .automatic }
    @objc private func pickBrightness(_ sender: NSMenuItem) { brightness = Double(sender.tag) / 100 }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "--simulate" where arguments.count > 2:
    Simulator.run(Array(arguments[2...]), output: arguments[1])
case "--read":
    let state = Engine.readDevices()
    print("mouse", state.mouse ?? [])
    for (led, c) in (state.keys ?? [:]).sorted(by: { ($0.key.group, $0.key.id) < ($1.key.group, $1.key.id) }) {
        print(led.group, led.id, c.r, c.g, c.b)
    }
case "--run" where arguments.count > 1:
    // Headless timed run, used to test against the real devices.
    let engine = Engine()
    engine.start()
    for _ in 0..<(Int(arguments[1]) ?? 5) { Thread.sleep(forTimeInterval: 1); print(engine.status) }
    engine.stop()
default:
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}

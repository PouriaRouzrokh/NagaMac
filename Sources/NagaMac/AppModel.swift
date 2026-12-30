import AppKit
import NagaCore
import ServiceManagement
import SwiftUI

/// The app as a whole: which mice are connected, which one is on screen, and what else on this Mac uses shortcuts.
@MainActor final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var mice: [Mouse] = []
    @Published private(set) var bluetooth: [MouseModel] = []
    @Published private(set) var unsupported: [RazerDevices.Unsupported] = []
    /// False until the first look for mice is done.
    @Published private(set) var hasLooked = false
    @Published private(set) var selection: Mouse.ID? { didSet { save(selection, "selectedMouse") } }

    @Published private(set) var index = ShortcutIndex([])
    @Published private(set) var modifierListeners: [(modifier: Modifiers, owner: String)] = []
    @Published private(set) var isScanning = false
    @Published private(set) var didDeepCheck = false
    @Published private(set) var lastFired: Shortcut?
    /// Read again whenever the app comes to the front, in case the setting was changed.
    @Published private(set) var citrixDropsAlt = Citrix.dropsAlt
    /// What a profile made from factory settings gets, so people can keep speeds they like.
    @Published var defaultStages: DPIStages { didSet { save(defaultStages, "defaultStages") } }
    /// "-pane Lighting" on the command line opens that page.
    @Published var pane: Pane? = UserDefaults.standard.string(forKey: "pane").flatMap(Pane.init) ?? .buttons
    @Published var isAddingProfile = false
    /// The profile whose name is being edited.
    @Published var renaming: Int?
    /// The first-time guide is open.
    @Published var isWelcoming = false
    /// The open test pages. While the app is in front and there is one, presses are shown instead of carried out.
    var testPages = Set<UUID>()
    private(set) var isDemo = false
    /// Set by the self-test, so it can press buttons without opening anything.
    var isRehearsing = false
    /// The demo opens the guide at its second step.
    var demoFirstButton = false
    var windowIsVisible = false { didSet { if windowIsVisible && !oldValue { Task { for m in mice where m.phase == .ready { await m.refresh() } } } } }

    /// The app in front, other than this one.
    private(set) var frontApp: String?
    private var records: [Mouse.ID: MouseRecord]
    private var watcher: DeviceWatcher?
    private var isLooking = false, mustLookAgain = false, mustRetry = false
    private var isPolling = false
    private var timers: [Timer] = []

    #if DEBUG
    static let isSelfTest = CommandLine.arguments.contains("-selftest")
    #else
    static let isSelfTest = false
    #endif

    private init() {
        defaultStages = Self.load("defaultStages") ?? .factory
        selection = Self.load("selectedMouse")
        records = Self.load("mice") ?? [:]
        if records.isEmpty, let old = Self.recordFromVersion1() {
            records[old.model] = old
            save(records, "mice")
        }
    }

    /// Version 1 knew one Naga V3 Pro and kept its settings one by one.
    private static func recordFromVersion1() -> MouseRecord? {
        let keys = ["profileNames", "profilePlatforms", "appRules", "macActions", "pointerSpeed", "switchedProfile"]
        guard keys.contains(where: { UserDefaults.standard.data(forKey: $0) != nil }) else { return nil }
        var r = MouseRecord(model: MouseModel.nagaV3Pro.id)
        r.profileNames = load("profileNames") ?? [:]
        r.platforms = load("profilePlatforms") ?? [:]
        r.appRules = load("appRules") ?? [:]
        r.macActions = load("macActions") ?? [:]
        r.speed = load("pointerSpeed") ?? PointerSpeed()
        r.switched = load("switchedProfile")
        return r
    }

    func start() {
        guard watcher == nil, !isDemo else { return }
        #if DEBUG
        if UserDefaults.standard.string(forKey: "demo") != nil {
            isDemo = true
            (records, defaultStages, selection) = ([:], .factory, nil)
            return Demo.run(self)
        }
        #endif
        isWelcoming = records.isEmpty && !UserDefaults.standard.bool(forKey: "welcomed")
        listen()
        frontApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        watcher = DeviceWatcher { [weak self] in Task { @MainActor in await self?.lookForMice() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.bundleIdentifier
            Task { @MainActor in await self?.appCameForward(id) }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.citrixDropsAlt = Citrix.dropsAlt }
        }
        // The menu bar menu can be open while the window isn't, so read what the mouse's own buttons changed.
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in if let self, !self.windowIsVisible { for m in self.shown { await m.poll(isVisible: true) } } }
        }
        timers = [
            .scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in Task { @MainActor in await self?.poll() } },
            .scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in for m in self?.mice ?? [] { await m.refreshInfo() } } },
        ]
        Task {
            await lookForMice()
            await scan(deep: false)
            #if DEBUG
            if Self.isSelfTest { await SelfTest.run(self) }
            #endif
        }
    }

    func finishWelcome() {
        isWelcoming = false
        if !isDemo { UserDefaults.standard.set(true, forKey: "welcomed") }
    }

    // MARK: Mice

    /// The mouse on screen.
    var mouse: Mouse? { shown.first { $0.id == selection } ?? shown.first }

    /// Leaves out a sleeping dongle that most likely belongs to a mouse that's here on its cable.
    var shown: [Mouse] {
        mice.filter { m in !m.isUnconfirmed || !mice.contains { $0 !== m && $0.model == m.model && !$0.isUnconfirmed } }
    }

    func choose(_ mouse: Mouse) { selection = mouse.id }

    /// Matches the list of mice to what's plugged in now.
    func lookForMice() async {
        guard !isDemo else { return }
        guard !isLooking else { mustLookAgain = true; return }
        isLooking = true
        repeat {
            (mustLookAgain, mustRetry) = (false, false)
            let found = await Task.detached { RazerDevices.find() }.value
            (bluetooth, unsupported) = (found.bluetooth, found.unsupported)
            var gone = mice.filter { m in !found.ports.contains { $0 == m.port } }
            // The cable comes first in the list, so it wins when a mouse is here twice.
            for port in found.ports where !mice.contains(where: { $0.port == port }) {
                guard let link = try? NagaConnection(port) else { mustRetry = true; continue }
                let answer = await Task.detached { Result { try NagaMouse(link).serial() } }.value
                let isAsleep = if case .failure = answer { true } else { false }
                await add(link, serial: (try? answer.get()) ?? nil, isAsleep: isAsleep, usbSerial: NagaMouse.serial(port.usbSerial), location: port.location, gone: &gone)
            }
            mice.removeAll { m in gone.contains { $0 === m } }
            hasLooked = true
        } while mustLookAgain
        isLooking = false
        for model in bluetooth { records.values.first { $0.model == model.id }?.speed.apply(onBluetooth: model) }
    }

    private func add(_ link: MouseLink, serial: String?, isAsleep: Bool, usbSerial: String?, location: Int, gone: inout [Mouse]) async {
        var id = serial ?? usbSerial ?? link.model.id
        if let known = mice.first(where: { $0.id == id }) {
            let isGone = gone.contains { $0 === known }, hasSerial = serial != nil || usbSerial != nil
            if isGone || (hasSerial && known.link.isWireless && !link.isWireless && !isAsleep) {
                // The same mouse, plugged in again or now on its cable.
                gone.removeAll { $0 === known }
                await known.move(to: link, isUnconfirmed: isAsleep)
                return
            }
            if hasSerial {
                // Its other connection. A cable that didn't answer yet is worth another try.
                if !link.isWireless, known.link.isWireless { mustRetry = true }
                return
            }
            // Without serial numbers, a second mouse of the same model is told apart by its socket.
            id += "-\(location)"
            guard !mice.contains(where: { $0.id == id }) else { return }
        }
        await insert(Mouse(id: id, link: link, record: record(id, link.model, isCertain: serial != nil), app: self, isUnconfirmed: isAsleep))
    }

    private func insert(_ mouse: Mouse) async {
        mice.append(mouse)
        await mouse.start()
    }

    /// What's saved for a mouse. Settings saved before its serial number was known become its own once the mouse has told us the number.
    private func record(_ id: Mouse.ID, _ model: MouseModel, isCertain: Bool) -> MouseRecord {
        if let r = records[id] { return r }
        guard isCertain, !mice.contains(where: { $0.id == model.id && !$0.isUnconfirmed }), let r = records.removeValue(forKey: model.id) else { return MouseRecord(model: model.id) }
        remember(r, for: id)
        return r
    }

    func remember(_ record: MouseRecord, for id: Mouse.ID) {
        let actions = macActions
        records[id] = record
        save(records, "mice")
        if macActions != actions { listen() }
    }

    private func poll() async {
        guard !isPolling else { return }
        isPolling = true
        defer { isPolling = false }
        if mustRetry { await lookForMice() }
        for m in mice {
            if m.isUnconfirmed { await identify(m) }
            await m.poll(isVisible: windowIsVisible && m === mouse)
        }
    }

    /// Asks a mouse that was asleep who it is.
    private func identify(_ m: Mouse) async {
        guard case .success(let answer) = await m.readSerial() else { return }
        if let serial = answer, serial != m.id {
            // Not the one its dongle was taken for, so take it from the top.
            mice.removeAll { $0 === m }
            await lookForMice()
        } else {
            await m.confirm(with: record(m.id, m.model, isCertain: answer != nil))
        }
    }

    // MARK: Mac actions

    /// The actions of every mouse this Mac knows.
    var macActions: [Shortcut: MacAction] { records.values.reduce(into: [:]) { $0.merge($1.macActions) { a, _ in a } } }

    private func listen() {
        HotkeyCenter.shared.onPress = { [weak self] in self?.pressed($0) }
        if !isDemo || Self.isSelfTest { HotkeyCenter.shared.listen(for: Array(macActions.keys)) }
    }

    private func pressed(_ shortcut: Shortcut) {
        lastFired = nil
        lastFired = shortcut
        guard testPages.isEmpty || !NSApp.isActive, !isRehearsing, let action = macActions[shortcut] else { return }
        if let problem = action.perform() { (mice.first { $0.record.macActions[shortcut] != nil } ?? mouse)?.status = .failed(problem) }
    }

    func appCameForward(_ id: String?) async {
        guard let id, id != Bundle.main.bundleIdentifier else { return }
        frontApp = id
        await withTaskGroup(of: Void.self) { group in for m in mice { group.addTask { await m.followFrontApp() } } }
    }

    // MARK: Shortcut check

    func scan(deep: Bool) async {
        guard !isScanning else { return }
        isScanning = true
        let menus = deep || didDeepCheck
        let result = await Task.detached {
            var uses = ShortcutScanner.scan()
            if menus { uses += ShortcutScanner.scanSandboxedApps() + ShortcutScanner.scanMenus() }
            return (ShortcutIndex(uses), ShortcutScanner.modifierListeners())
        }.value
        // The demo shows what every Mac has, and not what's installed on this one.
        index = isDemo ? ShortcutIndex(result.0.uses.filter { $0.owner == "macOS" || $0.reach == .common }) : result.0
        modifierListeners = isDemo ? [] : result.1
        if deep { didDeepCheck = true }
        isScanning = false
    }

    // MARK: Permissions and login

    var hasAccessibility: Bool { AXIsProcessTrusted() }

    func askForAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch { mouse?.status = .failed("macOS didn't change the login setting. \(error.localizedDescription)") }
        }
    }

    // MARK: Storage

    private func save(_ value: some Encodable, _ key: String) {
        guard !isDemo else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    #if DEBUG
    /// Read by the UI test.
    var lastSeen: Assignment?
    var lastRecorded: ButtonAction?
    var recorderFrame = CGRect.zero

    /// Shows simulated mice instead of real ones.
    func show(_ links: [SimulatedMouse], bluetooth: [MouseModel] = [], unsupported: [RazerDevices.Unsupported] = []) async {
        mice = []
        (self.bluetooth, self.unsupported) = (bluetooth, unsupported)
        for link in links { await insert(Mouse(id: link.serial, link: link, record: record(link.serial, link.model, isCertain: true), app: self)) }
        selection = mice.first?.id
        hasLooked = true
    }

    /// Drops every mouse and finds them again, as if they'd been unplugged.
    /// Adds a simulated mouse the way a real one is found.
    func plugIn(_ link: SimulatedMouse, usbSerial: String? = nil, location: Int = 1) async {
        var gone: [Mouse] = []
        let serial = link.isAsleep ? nil : NagaMouse.serial(link.serial)
        await add(link, serial: serial, isAsleep: link.isAsleep, usbSerial: usbSerial, location: location, gone: &gone)
        hasLooked = true
    }
    func pollNow() async { await poll() }
    func keep(_ record: MouseRecord, for id: Mouse.ID) { records[id] = record }
    func unplugAll() { mice = [] }

    func reconnect() async {
        let links = mice.compactMap { $0.link as? SimulatedMouse }
        mice = []
        if isDemo { await show(links) } else { await lookForMice() }
    }
    #endif
}

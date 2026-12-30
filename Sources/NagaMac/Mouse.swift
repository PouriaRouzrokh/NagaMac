import AppKit
import NagaCore

/// What a button is set to, including actions the Mac performs.
enum Assignment: Hashable {
    case device(ButtonAction)
    case mac(MacAction)

    func name(on platform: Platform, stages: DPIStages?) -> String {
        switch self {
        case .device(let a): a.name(on: platform, stages: stages)
        case .mac(let a): a.name
        }
    }
}

/// What this Mac remembers about one mouse. The mouse keeps everything else.
struct MouseRecord: Codable, Equatable {
    var model: String
    /// The person's own name for the mouse.
    var nickname: String?
    /// The side plate they chose, for mice that can't tell.
    var plate: SidePlate?
    var profileNames: [Int: String] = [:]
    var platforms: [Int: Platform] = [:]
    var appRules: [String: Int] = [:]
    var macActions: [Shortcut: MacAction] = [:]
    var speed = PointerSpeed()
    /// Set while an app's rule has changed the profile, so leaving the app can undo it.
    var switched: Switch?

    struct Switch: Codable, Equatable { var from: Int, to: Int }
}

/// One connected mouse: what it holds, and changes to it.
@MainActor final class Mouse: ObservableObject, Identifiable {
    enum Phase: Equatable { case reading, ready, asleep }
    enum Status: Equatable { case idle, saving, saved, failed(String) }

    /// Its serial number, or the model's name when it has none.
    let id: String
    let model: MouseModel
    @Published private(set) var phase = Phase.reading
    @Published var status = Status.idle
    @Published private(set) var info: DeviceInfo?
    @Published private(set) var profiles: [Int] = []
    @Published private(set) var active = 1
    /// The profile being switched to. Until it has been read, everything else here still belongs to `active`.
    @Published private(set) var next: Int?
    @Published private(set) var settings: ProfileSettings?
    @Published private(set) var buttons: [ButtonSlot: [UInt8]] = [:]
    @Published var record: MouseRecord { didSet { if record != oldValue { app.remember(record, for: id) } } }

    private(set) var link: MouseLink
    var port: MousePort? { (link as? NagaConnection)?.port }
    /// It was asleep when it was found, so `id` is a guess. Nothing is read or changed until the mouse has said who it is.
    private(set) var isUnconfirmed: Bool

    private unowned let app: AppModel
    private let io: DispatchQueue
    private var mouse: NagaMouse
    private var writes = 0
    /// Counts changes, so a reading that started before one isn't shown after it.
    private var edits = 0
    private var isFollowing = false
    /// The mouse was asleep when the app in front changed.
    private var mustFollow = false

    init(id: String, link: MouseLink, record: MouseRecord, app: AppModel, isUnconfirmed: Bool = false) {
        (self.id, self.link, self.record, self.app, self.isUnconfirmed) = (id, link, record, app, isUnconfirmed)
        model = link.model
        mouse = NagaMouse(link)
        io = DispatchQueue(label: "naga.io.\(id)", qos: .userInitiated)
    }

    /// The same mouse on another connection, such as the cable instead of the dongle.
    func move(to link: MouseLink, isUnconfirmed: Bool = false) async {
        self.link = link
        self.isUnconfirmed = isUnconfirmed
        mouse = NagaMouse(link)
        await start()
    }

    /// The mouse woke up and is the one it was taken for.
    func confirm(with record: MouseRecord) async {
        app.objectWillChange.send()
        isUnconfirmed = false
        self.record = record
        await start()
    }

    func start() async {
        applySpeed()
        await refresh()
        await followFrontApp()
    }

    var name: String { record.nickname ?? model.name }

    func setNickname(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        record.nickname = trimmed.isEmpty || trimmed == model.name ? nil : trimmed
    }

    // MARK: Reading

    private func run<T: Sendable>(_ work: @escaping @Sendable (NagaMouse) throws -> T) async throws -> T {
        let mouse = mouse
        return try await withCheckedThrowingContinuation { c in
            io.async { c.resume(with: Result { try work(mouse) }) }
        }
    }

    /// Fails when it doesn't answer, and succeeds with nil when it has no serial number.
    func readSerial() async -> Result<String?, Error> {
        do { return .success(try await run { try $0.serial() }) } catch { return .failure(error) }
    }

    func refresh() async {
        guard !isUnconfirmed else { phase = .asleep; return }
        while true {
            let link = link, edit = edits
            do {
                let r = try await run { m in
                    let active = try m.activeProfile()
                    return (try m.info(), try m.profiles(), active, try m.settings(profile: active), try m.buttons(profile: active))
                }
                guard link === self.link else { return }
                if edit != edits { continue }
                (info, profiles, active, settings, buttons) = r
                phase = .ready
            } catch {
                guard link === self.link else { return }
                settings = nil
                phase = .asleep
            }
            return
        }
    }

    func refreshInfo() async {
        guard phase == .ready else { return }
        if let new = try? await run({ try $0.info() }), new != info { info = new }
    }

    /// Follows changes made with the mouse's own buttons while the window is open.
    func poll(isVisible: Bool) async {
        if isUnconfirmed { return }
        if phase == .asleep { await refresh(); mustFollow = true }
        if mustFollow { await followFrontApp() }
        guard phase == .ready, isVisible, writes == 0, let before = settings, let info else { return }
        let profile = active, hasModes = model.hasWheelModes
        guard let now = try? await run({ m in
            (try m.activeProfile(), try m.stages(profile: profile), hasModes ? try m.wheelMode(profile: profile) : nil, try m.plate())
        }), writes == 0, settings == before, active == profile else { return }
        if now.0 != active || now.3 != info.plate { await refresh(); return }
        if now.1 != before.stages || now.2 != before.wheelMode {
            settings?.stages = now.1
            settings?.wheelMode = now.2
        }
    }

    /// Runs a write, shows its result, and re-reads the mouse if it failed.
    private func write(_ work: @escaping @Sendable (NagaMouse) throws -> Void) async -> Bool {
        writes += 1
        edits += 1
        status = .saving
        defer { writes -= 1 }
        do {
            try await run(work)
            showSaved()
            return true
        } catch {
            status = .failed(error.localizedDescription)
            await refresh()
            return false
        }
    }

    /// Changes the profile on screen. If the mouse's own button has moved it to another one, nothing is written.
    private func edit(_ work: @escaping @Sendable (NagaMouse, Int) throws -> Void) async -> Bool {
        let profile = active
        return await write { m in
            guard try m.activeProfile() == profile else { throw ProfileChanged() }
            try work(m, profile)
        }
    }

    private struct ProfileChanged: LocalizedError {
        var errorDescription: String? { "The mouse had switched to another profile, so nothing was changed. Try again." }
    }

    private func showSaved() {
        status = .saved
        Task {
            try? await Task.sleep(for: .seconds(2))
            if status == .saved { status = .idle }
        }
    }

    // MARK: Buttons

    /// The side plate on the mouse. Nil when the mouse can't tell and nobody has said.
    var plate: SidePlate? { info?.plate ?? record.plate }

    var bodyButtons: [MouseButton] { model.body.filter { buttons[ButtonSlot($0, .normal)] != nil } }
    var plateButtons: [MouseButton] { (plate?.buttons ?? []).filter { buttons[ButtonSlot($0, .normal)] != nil } }
    /// The buttons the mouse has right now.
    var present: [MouseButton] { bodyButtons + plateButtons }

    func assignment(_ slot: ButtonSlot) -> Assignment {
        let action = ButtonAction(bytes: buttons[slot] ?? slot.button.factoryBytes)
        if case .shortcut(let s) = action, let mac = record.macActions[s] { return .mac(mac) }
        return .device(action)
    }

    /// The name of what a button does, in the words of the computer this profile is for.
    func title(_ a: Assignment) -> String {
        if case .device(.profile(let n)) = a { return name(of: n) }
        return a.name(on: platform, stages: settings?.stages)
    }

    func isFactory(_ slot: ButtonSlot) -> Bool {
        ButtonAction(bytes: buttons[slot] ?? slot.button.factoryBytes) == ButtonAction(bytes: slot.button.factoryBytes)
    }

    /// Other buttons on this profile that already send the same shortcut.
    func buttons(doing action: ButtonAction, except slot: ButtonSlot) -> [MouseButton] {
        // An unchanged Hypershift copy of the same button isn't a clash.
        present.filter { $0 != slot.button && assignment(ButtonSlot($0, slot.layer)) == .device(action) }.sorted { $0.id < $1.id }
    }

    func assign(_ assignment: Assignment, to slot: ButtonSlot) async {
        switch assignment {
        case .device(let action): await setBytes(action.bytes, slot)
        case .mac(let action):
            guard let relay = await freeRelay() else {
                status = .failed("All hidden shortcuts for Mac actions are in use. Reset a button first.")
                return
            }
            record.macActions[relay] = action
            let profile = active
            // Keep it if the mouse went quiet, because the button may already be sending it.
            if await !setBytes(ButtonAction.shortcut(relay).bytes, slot), phase == .ready, active == profile,
               buttons[slot].map(ButtonAction.init(bytes:)) != .shortcut(relay) { record.macActions[relay] = nil }
        }
    }

    func resetButton(_ slot: ButtonSlot) async { await setBytes(slot.button.factoryBytes, slot) }

    @discardableResult private func setBytes(_ bytes: [UInt8], _ slot: ButtonSlot) async -> Bool {
        guard !slot.button.isLocked else { return false }
        let profile = active
        let ok = await edit { try $0.setButton(slot, bytes: bytes, profile: $1) }
        if ok, active == profile { buttons[slot] = bytes }
        return ok
    }

    /// A hidden shortcut no mouse uses. They arrive without saying which mouse sent them, so two mice can't share one.
    private func freeRelay() async -> Shortcut? {
        func free() -> Shortcut? {
            let taken = app.macActions
            return HotkeyCenter.relays.first { taken[$0] == nil && app.index.uses(of: $0).isEmpty && !ShortcutScanner.isClaimed($0) }
        }
        if let s = free() { return s }
        // Forget actions no button in any profile uses any more.
        guard let used = try? await run({ m in
            Set(try m.profiles().flatMap { try m.buttons(profile: $0).values }.compactMap { bytes -> Shortcut? in
                if case .shortcut(let s) = ButtonAction(bytes: bytes) { return s } else { return nil }
            })
        }) else { return nil }
        record.macActions = record.macActions.filter { used.contains($0.key) }
        return free()
    }

    // MARK: Settings

    /// Shows the change at once, then stores it in the mouse.
    func change<V: Sendable>(_ path: WritableKeyPath<ProfileSettings, V>, to value: V,
                             _ store: @escaping @Sendable (NagaMouse, V, Int) throws -> Void) {
        guard settings != nil else { return }
        settings![keyPath: path] = value
        edits += 1
        Task { _ = await edit { try store($0, value, $1) } }
    }

    func setStages(_ stages: DPIStages) { change(\.stages, to: stages) { try $0.setStages($1, profile: $2) } }

    /// Choosing a mode also lets the scroll mode button reach it, because the mouse insists on that.
    func setWheelMode(_ mode: WheelMode) {
        settings?.wheelCycle?.insert(mode)
        change(\.wheelMode, to: mode) { if let mode = $1 { try $0.setWheelMode(mode, profile: $2) } }
    }

    func setSleep(seconds: Int) {
        info?.sleepSeconds = seconds
        edits += 1
        Task { _ = await write { try $0.setSleep(seconds: seconds) } }
    }

    func setLowBattery(percent: Int) {
        info?.lowBatteryPercent = percent
        edits += 1
        Task { _ = await write { try $0.setLowBattery(percent: percent) } }
    }

    func applySpeed() { record.speed.apply(to: port) }

    /// Pointer and scroll speed on this Mac only.
    var speed: PointerSpeed {
        get { record.speed }
        set { record.speed = newValue; applySpeed() }
    }

    // MARK: Profiles

    var hasProfiles: Bool { model.profileSlots > 1 }
    func name(of profile: Int) -> String { record.profileNames[profile] ?? (hasProfiles ? "Profile \(profile)" : "Settings") }

    func rename(_ profile: Int, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        record.profileNames[profile] = trimmed.isEmpty ? nil : trimmed
    }

    /// What the active profile is made for.
    var platform: Platform { platform(of: active) }
    func platform(of profile: Int) -> Platform { record.platforms[profile] ?? .mac }
    func setPlatform(_ platform: Platform, of profile: Int) { record.platforms[profile] = platform }

    /// Buttons whose action was made for the other kind of computer: ⌘ shortcuts and Mac-only actions on a Windows profile.
    var mismatched: [ButtonSlot] {
        guard platform == .windows else { return [] }
        return model.layers.flatMap { layer in present.map { ButtonSlot($0, layer) } }.filter { slot in
            switch assignment(slot) {
            case .mac: true
            case .device(.shortcut(let s)), .device(.doublePress(let s)): s.modifiers.contains(.command) && !WindowsShortcuts.features.contains { $0.shortcut == s }
            default: false
            }
        }.sorted { ($0.layer.rawValue, $0.button.id) < ($1.layer.rawValue, $1.button.id) }
    }

    /// Trades ⌘ for Ctrl on the given buttons. Mac-only actions have no Windows version, so they're left alone.
    func convertToWindows(_ slots: [ButtonSlot]) async {
        for slot in slots {
            switch assignment(slot) {
            case .device(.shortcut(let s)) where s.modifiers.contains(.command): await setBytes(ButtonAction.shortcut(s.converted(to: .windows)).bytes, slot)
            case .device(.doublePress(let s)) where s.modifiers.contains(.command): await setBytes(ButtonAction.doublePress(s.converted(to: .windows)).bytes, slot)
            default: break
            }
        }
    }

    func select(_ profile: Int) async {
        record.switched = nil
        await activate(profile)
    }

    @discardableResult private func activate(_ profile: Int) async -> Bool {
        guard phase == .ready, profiles.contains(profile) else { return false }
        next = profile
        defer { if next == profile { next = nil } }
        // The mouse's own button may have moved it since it was last read, so ask instead of trusting `active`.
        guard await write({ if try $0.activeProfile() != profile { try $0.activate(profile: profile) } }) else { return false }
        await refresh()
        return active == profile
    }

    var canAddProfile: Bool { phase == .ready && profiles.count < model.profileSlots && status != .saving }

    /// Factory settings with this person's own DPI stages.
    var cleanSettings: ProfileSettings {
        var s = model.factorySettings
        s.stages = app.defaultStages.limited(to: model.maxDPI)
        // Leave out what this mouse turned out not to have.
        if let now = settings {
            if now.scrollAcceleration == nil { s.scrollAcceleration = nil }
            if now.smartReel == nil { s.smartReel = nil }
            // Older mice have one polling rate for all profiles.
            if !model.isTested { s.polling = now.polling }
            if now.brightness == nil { s.brightness = nil }
            s.lights = s.lights.filter { now.lights[$0.key] != nil }
        }
        return s
    }

    func addProfile(named name: String = "", for platform: Platform, in apps: [String] = [], copying: Bool = true, converting: Bool = false) async {
        let source = active, clean = cleanSettings, layout = buttons.mapValues { _ in [UInt8]() }.keys.map { ($0, $0.button.factoryBytes) }
        writes += 1
        edits += 1
        status = .saving
        do {
            let new = try await run {
                try copying ? $0.createProfile(copying: source) : $0.createProfile(with: clean, buttons: Dictionary(uniqueKeysWithValues: layout))
            }
            rename(new, to: name)
            record.platforms[new] = platform
            setApps(apps, of: new)
            writes -= 1
            showSaved()
            await refresh()
            await select(new)
            if converting, active == new { await convertToWindows(Array(buttons.keys)) }
        } catch {
            writes -= 1
            status = .failed(error.localizedDescription)
            await refresh()
        }
    }

    func delete(_ profile: Int) async {
        guard profile != 1 else { return }
        if await write({ try $0.deleteProfile(profile) }) {
            record.profileNames[profile] = nil
            record.platforms[profile] = nil
            record.appRules = record.appRules.filter { $0.value != profile }
            if record.switched?.from == profile || record.switched?.to == profile { record.switched = nil }
            await refresh()
        }
    }

    func resetActiveProfile() async {
        let clean = cleanSettings, slots = buttons.keys.filter { !$0.button.isLocked }
        _ = await edit { m, profile in
            try m.apply(clean, profile: profile)
            for slot in slots { try m.setButton(slot, bytes: slot.button.factoryBytes, profile: profile) }
        }
        await refresh()
    }

    // MARK: Apps

    func setRule(app bundleID: String, profile: Int?) { record.appRules[bundleID] = profile }

    /// The apps a profile is limited to. Empty means every app.
    func apps(of profile: Int) -> [String] { record.appRules.filter { $0.value == profile }.keys.sorted(by: InstalledApp.byName) }

    /// An app has one profile at most, so it leaves any other.
    func setApps(_ apps: [String], of profile: Int) {
        var rules = record.appRules.filter { $0.value != profile }
        for id in apps { rules[id] = profile }
        record.appRules = rules
    }

    /// Switches to the profile chosen for the app in front, or back to the one in use before. Without a rule, nothing changes.
    func followFrontApp() async {
        guard hasProfiles, !isUnconfirmed, !isFollowing else { return }
        isFollowing = true
        defer { isFollowing = false }
        var handled: String?
        repeat {
            handled = app.frontApp
            mustFollow = false
            guard phase == .ready, let handled, record.appRules[handled] != nil || record.switched != nil else { continue }
            // The mouse's own buttons change the profile too, so ask the mouse.
            guard let now = try? await run({ try $0.activeProfile() }) else { mustFollow = true; continue }
            if now != active { await refresh() }
            if let wanted = record.appRules[handled] {
                if now == wanted { continue }
                if await activate(wanted) { record.switched = .init(from: record.switched?.from ?? now, to: wanted) } else { mustFollow = profiles.contains(wanted) }
            } else if let s = record.switched {
                if now != s.to { record.switched = nil } else if await activate(s.from) || !profiles.contains(s.from) { record.switched = nil } else { mustFollow = true }
            }
        } while handled != app.frontApp
    }

    // MARK: Advice

    /// Whether a button's action has no effect on the computer or in an app this profile is for.
    func warning(for slot: ButtonSlot) -> String? {
        if mismatched.contains(slot) { return "Made for a Mac, so it won't work in Windows" }
        if sendsPlainAlt(assignment(slot)), record.appRules[Citrix.viewerID] == active, app.citrixDropsAlt { return "Citrix Viewer ignores Alt until you change a setting. Select the button to see how." }
        return nil
    }

    /// Alt without ⌘. Citrix Viewer only passes that on in its Scancode mode.
    func sendsPlainAlt(_ a: Assignment) -> Bool {
        switch a {
        case .device(.shortcut(let s)), .device(.doublePress(let s)): s.modifiers.contains(.option) && !s.modifiers.contains(.command)
        default: false
        }
    }

    func dropsAlt(in bundleID: String) -> Bool {
        bundleID == Citrix.viewerID && app.citrixDropsAlt && model.layers.contains { layer in present.contains { sendsPlainAlt(assignment(ButtonSlot($0, layer))) } }
    }

    /// A Windows profile meets this Mac's shortcuts too when an app here, such as a remote desktop, switches to it.
    var checksMac: Bool { platform != .windows || record.appRules.values.contains(active) }

    /// What a shortcut on the active profile could clash with.
    var conflictIndex: ShortcutIndex {
        switch platform {
        case .mac: app.index
        case .windows: ShortcutIndex(WindowsShortcuts.uses + (checksMac ? app.index.uses.filter { $0.reach == .everywhere } : []))
        case .both: ShortcutIndex(app.index.uses + WindowsShortcuts.uses)
        }
    }

    #if DEBUG
    /// Changes the profile the way the mouse's own button does, without the app knowing.
    func pressProfileButton(_ profile: Int) async { try? await run { try $0.activate(profile: profile) } }
    func forget(_ shortcut: Shortcut) { record.macActions[shortcut] = nil }
    #endif
}

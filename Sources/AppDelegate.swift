import AppKit
import IOKit.pwr_mgt
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum State {
        case disarmed
        case waitingForClose            // armed by the user, waiting for the lid to shut
        case armed(baseline: Double)    // lid closed; opening it triggers
        case entryDelay(baseline: Double, remaining: Int)  // lid opened; chirping before siren
        case alarming(baseline: Double)
    }

    /// Lid counts as closed at or below this angle.
    private static let closedDegrees = 10.0

    private var state: State = .disarmed
    private var statusItem: NSStatusItem!
    private let sensor = LidAngleSensor()
    private let siren = Siren()

    private var pollTimer: Timer?
    private var entryTimer: Timer?
    private var volumeEnforceTimer: Timer?
    private var savedVolume: Float32?
    private var sleepAssertion: IOPMAssertionID = 0
    private var closeStreak = 0
    private var openStreak = 0

    private var thresholdDegrees: Double {
        get { max(UserDefaults.standard.double(forKey: "threshold"), 0) == 0 ? 3 : UserDefaults.standard.double(forKey: "threshold") }
        set { UserDefaults.standard.set(newValue, forKey: "threshold") }
    }
    /// Seconds of warning chirps after the lid opens before the full siren fires,
    /// so the owner can disarm. 0 = siren immediately.
    private var entryDelaySeconds: Int {
        get { UserDefaults.standard.object(forKey: "entryDelay") as? Int ?? 10 }
        set { UserDefaults.standard.set(newValue, forKey: "entryDelay") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatusIcon()

        if sensor == nil {
            EventLog.append("STARTUP — lid angle sensor not found")
        } else {
            EventLog.append("STARTUP — sensor OK, lid at \(formattedAngle())")
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        disarm(reason: "app quit")
    }

    // MARK: - State transitions

    private func beginArming(lockScreen: Bool) {
        guard sensor != nil else { return }
        SnapshotCamera.shared.primePermission()
        if lockScreen { self.lockScreen() }

        state = .waitingForClose
        closeStreak = 0
        openStreak = 0
        preventIdleSleep(true)  // stay awake with the lid open so the close is never missed
        EventLog.append("PENDING — waiting for lid close (threshold \(Int(thresholdDegrees))°, entry delay \(entryDelaySeconds)s)")
        updateStatusIcon()

        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    private func poll() {
        switch state {
        case .waitingForClose:
            guard let angle = sensor?.angle() else { return }
            if angle <= Self.closedDegrees {
                closeStreak += 1
                if closeStreak >= 2 { arm(baseline: angle) }
            } else {
                closeStreak = 0
            }
        case .armed(let baseline):
            guard let angle = sensor?.angle() else { return }
            if angle - baseline >= thresholdDegrees {
                openStreak += 1
                // Two consecutive readings (200 ms) filters out a single glitchy sample.
                if openStreak >= 2 { beginTrigger(baseline: baseline, current: angle) }
            } else {
                openStreak = 0
            }
        default:
            break
        }
    }

    private func arm(baseline: Double) {
        state = .armed(baseline: baseline)
        openStreak = 0
        EventLog.append("ARMED — lid closed at \(Int(baseline))°")
        updateStatusIcon()
    }

    private func beginTrigger(baseline: Double, current: Double) {
        EventLog.append("TRIGGERED — lid opened to \(Int(current))° (armed at \(Int(baseline))°)")
        // Start photographing immediately — harmless if it turns out to be the owner.
        SnapshotCamera.shared.captureBurst(count: 5)
        savedVolume = VolumeControl.currentVolume()

        let delay = entryDelaySeconds
        guard delay > 0 else {
            fullAlarm(baseline: baseline)
            return
        }
        // Make sure the warning chirps are audible without going full blast yet.
        VolumeControl.setMuted(false)
        VolumeControl.setVolume(0.4)

        var remaining = delay
        state = .entryDelay(baseline: baseline, remaining: remaining)
        updateStatusIcon()
        NSSound(named: "Ping")?.play()

        entryTimer?.invalidate()
        entryTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            guard let self else { return }
            remaining -= 1
            if remaining <= 0 {
                timer.invalidate()
                EventLog.append("SIREN — entry delay of \(delay)s expired")
                self.fullAlarm(baseline: baseline)
            } else {
                self.state = .entryDelay(baseline: baseline, remaining: remaining)
                self.updateStatusIcon()
                NSSound(named: "Ping")?.play()
            }
        }
    }

    private func fullAlarm(baseline: Double) {
        state = .alarming(baseline: baseline)
        updateStatusIcon()
        forceVolume()
        siren.start()
        SnapshotCamera.shared.captureBurst(count: 3)

        // Keep re-forcing volume so the mute key can't silence it.
        volumeEnforceTimer?.invalidate()
        volumeEnforceTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.forceVolume()
        }
    }

    private func forceVolume() {
        VolumeControl.setMuted(false)
        VolumeControl.setVolume(1.0)
    }

    private func disarm(reason: String) {
        let wasActive: Bool
        switch state {
        case .disarmed: wasActive = false
        default: wasActive = true
        }
        pollTimer?.invalidate(); pollTimer = nil
        entryTimer?.invalidate(); entryTimer = nil
        volumeEnforceTimer?.invalidate(); volumeEnforceTimer = nil
        siren.stop()
        if let volume = savedVolume {
            VolumeControl.setVolume(volume)
            savedVolume = nil
        }
        preventIdleSleep(false)
        if wasActive { EventLog.append("DISARMED (\(reason))") }
        state = .disarmed
        updateStatusIcon()
    }

    // MARK: - System helpers

    private func preventIdleSleep(_ prevent: Bool) {
        if prevent, sleepAssertion == 0 {
            IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Flytrap armed" as CFString,
                &sleepAssertion)
        } else if !prevent, sleepAssertion != 0 {
            IOPMAssertionRelease(sleepAssertion)
            sleepAssertion = 0
        }
    }

    private func lockScreen() {
        typealias LockFn = @convention(c) () -> Int32
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
           let sym = dlsym(handle, "SACLockScreenImmediate") {
            _ = unsafeBitCast(sym, to: LockFn.self)()
            return
        }
        // Fallback: switch to the login window.
        let process = Process()
        process.executableURL = URL(fileURLWithPath:
            "/System/Library/CoreServices/Menu Extras/User.menu/Contents/Resources/CGSession")
        process.arguments = ["-suspend"]
        try? process.run()
    }

    @objc private func didWake() {
        // The Mac sleeps once the lid closes while armed. A thief opening it wakes
        // the Mac and lands here — check twice to satisfy the two-reading streak.
        if case .armed = state {
            EventLog.append("WAKE while armed — checking lid")
            poll()
            poll()
        }
    }

    // MARK: - UI

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        let symbol: String
        var title = ""
        var tint: NSColor?
        switch state {
        case .disarmed:
            symbol = "shield.slash"
        case .waitingForClose:
            symbol = "shield"
            title = " close lid"
        case .armed:
            symbol = "shield.fill"
        case .entryDelay(_, let remaining):
            symbol = "exclamationmark.shield.fill"
            title = " \(remaining)"
            tint = .systemOrange
        case .alarming:
            symbol = "exclamationmark.shield.fill"
            title = " ALARM"
            tint = .systemRed
        }
        var image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Flytrap")
        if let tint, let base = image {
            image = base.withSymbolConfiguration(.init(paletteColors: [tint]))
            image?.isTemplate = false
        }
        button.image = image
        button.title = title
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeft
    }

    private func formattedAngle() -> String {
        if let angle = sensor?.angle() { return "\(Int(angle))°" }
        return "—"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let stateText: String
        switch state {
        case .disarmed: stateText = "Disarmed"
        case .waitingForClose: stateText = "Close the lid to arm"
        case .armed: stateText = "Armed (lid closed)"
        case .entryDelay(_, let r): stateText = "SIREN IN \(r)s — DISARM NOW"
        case .alarming: stateText = "ALARM!"
        }
        let status = NSMenuItem(title: "Lid: \(formattedAngle())  •  \(stateText)", action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        if sensor == nil {
            let warn = NSMenuItem(title: "⚠️ Lid angle sensor not found", action: nil, keyEquivalent: "")
            warn.isEnabled = false
            menu.addItem(warn)
        }
        menu.addItem(.separator())

        switch state {
        case .disarmed:
            menu.addItem(makeItem("Arm (arms when lid closes)", #selector(armClicked), "a"))
            menu.addItem(makeItem("Arm & Lock Screen", #selector(armAndLockClicked), "l"))
            menu.addItem(makeItem("Test Alarm (2s)", #selector(testAlarmClicked), "t"))
        case .waitingForClose:
            menu.addItem(makeItem("Cancel Arming", #selector(disarmClicked), "d"))
        case .armed:
            menu.addItem(makeItem("Disarm", #selector(disarmClicked), "d"))
        case .entryDelay:
            menu.addItem(makeItem("Disarm", #selector(disarmClicked), "d"))
        case .alarming:
            menu.addItem(makeItem("Stop Alarm & Disarm", #selector(disarmClicked), "d"))
        }
        menu.addItem(.separator())

        let thresholdMenu = NSMenu()
        for degrees in [2.0, 3.0, 5.0, 10.0] {
            let item = NSMenuItem(title: "\(Int(degrees))°", action: #selector(thresholdClicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = degrees
            item.state = thresholdDegrees == degrees ? .on : .off
            thresholdMenu.addItem(item)
        }
        let thresholdItem = NSMenuItem(title: "Trigger Threshold", action: nil, keyEquivalent: "")
        thresholdItem.submenu = thresholdMenu
        menu.addItem(thresholdItem)

        let delayMenu = NSMenu()
        for seconds in [0, 5, 10, 15, 30] {
            let item = NSMenuItem(title: seconds == 0 ? "None (siren immediately)" : "\(seconds)s", action: #selector(entryDelayClicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = seconds
            item.state = entryDelaySeconds == seconds ? .on : .off
            delayMenu.addItem(item)
        }
        let delayItem = NSMenuItem(title: "Entry Delay (time to disarm)", action: nil, keyEquivalent: "")
        delayItem.submenu = delayMenu
        menu.addItem(delayItem)

        menu.addItem(.separator())
        menu.addItem(makeItem("Open Snapshots Folder", #selector(openSnapshotsClicked), ""))
        menu.addItem(makeItem("Open Event Log", #selector(openLogClicked), ""))

        let loginItem = makeItem("Launch at Login", #selector(loginToggleClicked), "")
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())
        menu.addItem(makeItem("Quit Flytrap", #selector(quitClicked), "q"))
    }

    private func makeItem(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    // MARK: - Actions

    @objc private func armClicked() { beginArming(lockScreen: false) }
    @objc private func armAndLockClicked() { beginArming(lockScreen: true) }
    @objc private func disarmClicked() { disarm(reason: "user") }

    @objc private func testAlarmClicked() {
        SnapshotCamera.shared.primePermission()
        EventLog.append("TEST alarm")
        siren.start(volume: 0.5)
        SnapshotCamera.shared.captureBurst(count: 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self, case .disarmed = self.state else { return }
            self.siren.stop()
        }
    }

    @objc private func thresholdClicked(_ sender: NSMenuItem) {
        if let degrees = sender.representedObject as? Double { thresholdDegrees = degrees }
    }

    @objc private func entryDelayClicked(_ sender: NSMenuItem) {
        if let seconds = sender.representedObject as? Int { entryDelaySeconds = seconds }
    }

    @objc private func openSnapshotsClicked() {
        NSWorkspace.shared.open(SnapshotCamera.snapshotsDirectory)
    }

    @objc private func openLogClicked() {
        NSWorkspace.shared.open(EventLog.fileURL)
    }

    @objc private func loginToggleClicked() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            EventLog.append("Launch-at-login toggle failed: \(error.localizedDescription)")
        }
    }

    @objc private func quitClicked() {
        NSApp.terminate(nil)
    }
}

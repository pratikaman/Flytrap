import AppKit
import Combine
import IOKit.pwr_mgt
import ServiceManagement

/// The trap's state machine. Arm → wait for the lid to close → armed →
/// lid opens → chirping entry delay → full siren.
final class AlarmController: ObservableObject {
    enum Phase: Equatable {
        case disarmed
        case waitingForClose            // armed by the user, waiting for the lid to shut
        case armed(baseline: Double)    // lid closed; opening it triggers
        case entryDelay(baseline: Double, remaining: Int)  // lid opened; chirping before siren
        case alarming(baseline: Double)
    }

    /// Lid counts as closed at or below this angle.
    static let closedDegrees = 10.0

    @Published private(set) var phase: Phase = .disarmed
    @Published private(set) var angle: Double = 0
    @Published private(set) var lastEvent = "Fresh out of the nursery."
    let sensorAvailable: Bool

    @Published var thresholdDegrees: Double {
        didSet { UserDefaults.standard.set(thresholdDegrees, forKey: "threshold") }
    }
    /// Seconds of warning chirps after the lid opens before the full siren fires,
    /// so the owner can disarm. 0 = siren immediately.
    @Published var entryDelaySeconds: Int {
        didSet { UserDefaults.standard.set(entryDelaySeconds, forKey: "entryDelay") }
    }
    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if launchAtLogin { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch {
                note("Launch-at-login toggle failed: \(error.localizedDescription)")
                launchAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }

    private let sensor = LidAngleSensor()
    private let siren = Siren()
    private var pollTimer: Timer?
    private var entryTimer: Timer?
    private var volumeEnforceTimer: Timer?
    private var savedVolume: Float32?
    private var sleepAssertion: IOPMAssertionID = 0
    private var closeStreak = 0
    private var openStreak = 0

    init() {
        let defaults = UserDefaults.standard
        let threshold = defaults.double(forKey: "threshold")
        thresholdDegrees = threshold == 0 ? 3 : threshold
        entryDelaySeconds = defaults.object(forKey: "entryDelay") as? Int ?? 10
        launchAtLogin = SMAppService.mainApp.status == .enabled
        sensorAvailable = sensor != nil

        if let start = sensor?.angle() {
            angle = start
            EventLog.append("STARTUP — sensor OK, lid at \(Int(start))°")
        } else {
            EventLog.append("STARTUP — lid angle sensor not found")
            lastEvent = "No hinge sensor on this Mac. 😢"
        }

        // One always-on poll: feeds the live gauge and drives the state machine.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.poll()
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    // MARK: - Polling / state machine

    private func poll() {
        guard let reading = sensor?.angle() else { return }
        if Int(reading) != Int(angle) { angle = reading }

        switch phase {
        case .waitingForClose:
            if reading <= Self.closedDegrees {
                closeStreak += 1
                if closeStreak >= 2 { arm(baseline: reading) }
            } else {
                closeStreak = 0
            }
        case .armed(let baseline):
            if reading - baseline >= thresholdDegrees {
                openStreak += 1
                // Two consecutive readings (200 ms) filters out a single glitchy sample.
                if openStreak >= 2 { beginTrigger(baseline: baseline, current: reading) }
            } else {
                openStreak = 0
            }
        default:
            break
        }
    }

    // MARK: - Transitions

    func beginArming(lockScreen: Bool) {
        guard sensorAvailable else { return }
        SnapshotCamera.shared.primePermission()
        if lockScreen { self.lockScreen() }

        phase = .waitingForClose
        closeStreak = 0
        openStreak = 0
        preventIdleSleep(true)  // stay awake with the lid open so the close is never missed
        note("PENDING — waiting for lid close (threshold \(Int(thresholdDegrees))°, entry delay \(entryDelaySeconds)s)",
             ui: "Close the lid to set the trap…")
    }

    private func arm(baseline: Double) {
        phase = .armed(baseline: baseline)
        openStreak = 0
        note("ARMED — lid closed at \(Int(baseline))°", ui: "Trap set. Lid closed at \(Int(baseline))°.")
    }

    private func beginTrigger(baseline: Double, current: Double) {
        note("TRIGGERED — lid opened to \(Int(current))° (armed at \(Int(baseline))°)",
             ui: "Lid opened to \(Int(current))°!")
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
        phase = .entryDelay(baseline: baseline, remaining: remaining)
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
                self.phase = .entryDelay(baseline: baseline, remaining: remaining)
                NSSound(named: "Ping")?.play()
            }
        }
    }

    private func fullAlarm(baseline: Double) {
        phase = .alarming(baseline: baseline)
        lastEvent = "SNAPPED! Siren live, camera rolling."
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

    func disarm() {
        let wasActive = phase != .disarmed
        entryTimer?.invalidate(); entryTimer = nil
        volumeEnforceTimer?.invalidate(); volumeEnforceTimer = nil
        siren.stop()
        if let volume = savedVolume {
            VolumeControl.setVolume(volume)
            savedVolume = nil
        }
        preventIdleSleep(false)
        if wasActive { note("DISARMED (user)", ui: "Disarmed. At ease. 🌿") }
        phase = .disarmed
    }

    func testAlarm() {
        guard phase == .disarmed else { return }
        SnapshotCamera.shared.primePermission()
        note("TEST alarm", ui: "Poked the trap — 2s preview.")
        siren.start(volume: 0.5)
        SnapshotCamera.shared.captureBurst(count: 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self, self.phase == .disarmed else { return }
            self.siren.stop()
        }
    }

    func quit() {
        disarm()
        NSApp.terminate(nil)
    }

    private func note(_ logLine: String, ui: String? = nil) {
        EventLog.append(logLine)
        lastEvent = ui ?? logLine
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
        if case .armed = phase {
            EventLog.append("WAKE while armed — checking lid")
            poll()
            poll()
        }
    }
}

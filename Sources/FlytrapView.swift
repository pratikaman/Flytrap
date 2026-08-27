import SwiftUI

// MARK: - Theme (same family as PostureMalone: near-black, cards, one loud accent)

enum Theme {
    static let bg = Color(red: 0.055, green: 0.067, blue: 0.086)      // #0E1116
    static let card = Color(red: 0.090, green: 0.102, blue: 0.129)    // #171A21
    static let cardStroke = Color.white.opacity(0.06)
    static let leaf = Color(red: 0.290, green: 0.870, blue: 0.500)    // trap green
    static let amber = Color(red: 0.960, green: 0.650, blue: 0.140)
    static let alert = Color(red: 0.950, green: 0.330, blue: 0.300)
    static let dim = Color.white.opacity(0.55)
    static let faint = Color.white.opacity(0.35)
}

private struct Card: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.cardStroke))
    }
}

// MARK: - Popover

struct FlytrapView: View {
    @ObservedObject var controller: AlarmController

    var body: some View {
        VStack(spacing: 10) {
            header
            lidCard
            statusCard
            actions
            settingsCard
            footer
        }
        .padding(12)
        .frame(width: 300)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "camera.macro")
                .foregroundColor(Theme.leaf)
            (Text("FLY").foregroundColor(.white)
             + Text("TRAP").foregroundColor(Theme.leaf))
                .font(.system(size: 15, weight: .heavy, design: .monospaced))
            Spacer()
            Text("lid alarm")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(Theme.faint)
        }
        .padding(.horizontal, 2)
    }

    // MARK: Live lid gauge — a tiny side-view MacBook mirroring the real hinge

    private var lidCard: some View {
        HStack(spacing: 16) {
            ZStack(alignment: .bottomLeading) {
                Capsule().fill(Theme.dim)
                    .frame(width: 62, height: 5)
                Capsule().fill(gaugeColor)
                    .frame(width: 62, height: 5)
                    .rotationEffect(.degrees(-controller.angle), anchor: .leading)
                    .animation(.spring(response: 0.35, dampingFraction: 0.75), value: controller.angle)
                Circle().fill(Color.white.opacity(0.8))
                    .frame(width: 7, height: 7)
                    .offset(x: -1, y: 1)
            }
            .frame(width: 70, height: 66, alignment: .bottomLeading)
            .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(Int(controller.angle))°")
                    .font(.system(size: 30, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .contentTransition(.numericText())
                Text("says the hinge")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Theme.faint)
            }
            Spacer()
        }
        .modifier(Card())
    }

    private var gaugeColor: Color {
        switch controller.phase {
        case .alarming: return Theme.alert
        case .entryDelay: return Theme.amber
        default: return Theme.leaf
        }
    }

    // MARK: Status

    private var statusCard: some View {
        let (icon, color, headline, quip) = statusContent
        return HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundColor(color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(headline)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundColor(color)
                Text(quip)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if case .entryDelay(_, let remaining) = controller.phase {
                Text("\(remaining)")
                    .font(.system(size: 28, weight: .heavy, design: .monospaced))
                    .foregroundColor(Theme.amber)
                    .contentTransition(.numericText())
            }
        }
        .modifier(Card())
    }

    private var statusContent: (String, Color, String, String) {
        if !controller.sensorAvailable {
            return ("questionmark.diamond.fill", Theme.amber, "No hinge sensor",
                    "This Mac keeps its lid angle a secret.")
        }
        switch controller.phase {
        case .disarmed:
            return ("leaf.fill", Theme.leaf, "Dormant",
                    "Trap's open. Just photosynthesizing.")
        case .waitingForClose:
            return ("arrow.down.to.line.compact", Theme.amber, "Setting the trap…",
                    "Close the lid — it arms itself.")
        case .armed:
            return ("shield.fill", Theme.leaf, "Armed",
                    "Touch it and find out.")
        case .entryDelay:
            return ("timer", Theme.amber, "Prove it's you",
                    "Chirping… disarm before it bites!")
        case .alarming:
            return ("exclamationmark.shield.fill", Theme.alert, "SNAPPED!",
                    "Say cheese — camera's rolling. 📸")
        }
    }

    // MARK: Actions

    @ViewBuilder private var actions: some View {
        switch controller.phase {
        case .disarmed:
            VStack(spacing: 6) {
                bigButton("Arm the Trap", icon: "shield.fill", fill: Theme.leaf, fg: .black) {
                    controller.beginArming(lockScreen: false)
                }
                bigButton("Arm & Lock Screen", icon: "lock.fill", fill: Theme.card, fg: .white) {
                    controller.beginArming(lockScreen: true)
                }
                Button(action: { controller.testAlarm() }) {
                    Text("poke the trap · 2s test")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(Theme.faint)
                }
                .buttonStyle(.plain)
            }
            .disabled(!controller.sensorAvailable)
        case .waitingForClose:
            bigButton("Cancel", icon: "xmark", fill: Theme.card, fg: .white) {
                controller.disarm()
            }
        case .armed:
            bigButton("Disarm", icon: "shield.slash", fill: Theme.card, fg: .white) {
                controller.disarm()
            }
        case .entryDelay:
            bigButton("DISARM — IT'S ME", icon: "hand.raised.fill", fill: Theme.amber, fg: .black) {
                controller.disarm()
            }
        case .alarming:
            bigButton("STOP THE SIREN", icon: "speaker.slash.fill", fill: Theme.alert, fg: .white) {
                controller.disarm()
            }
        }
    }

    private func bigButton(_ title: String, icon: String, fill: Color, fg: Color,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: icon)
                Text(title)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
            }
            .foregroundColor(fg)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.cardStroke))
        }
        .buttonStyle(.plain)
    }

    // MARK: Settings

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            settingRow("Sensitivity", caption: "lid movement that trips it") {
                Picker("", selection: $controller.thresholdDegrees) {
                    Text("2°").tag(2.0)
                    Text("3°").tag(3.0)
                    Text("5°").tag(5.0)
                    Text("10°").tag(10.0)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            settingRow("Grace period", caption: "seconds of chirps before the siren") {
                Picker("", selection: $controller.entryDelaySeconds) {
                    Text("off").tag(0)
                    Text("5").tag(5)
                    Text("10").tag(10)
                    Text("15").tag(15)
                    Text("30").tag(30)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            Toggle(isOn: $controller.launchAtLogin) {
                Text("Launch at login")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(Theme.dim)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .tint(Theme.leaf)
        }
        .modifier(Card())
    }

    private func settingRow<Content: View>(_ title: String, caption: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                Spacer()
                Text(caption)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(Theme.faint)
            }
            content()
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "clock")
                    .font(.system(size: 9))
                    .foregroundColor(Theme.faint)
                Text(controller.lastEvent)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Theme.dim)
                    .lineLimit(1)
                Spacer()
            }
            HStack(spacing: 6) {
                chipButton("photo.stack", "evidence") {
                    NSWorkspace.shared.open(SnapshotCamera.snapshotsDirectory)
                }
                chipButton("list.bullet.rectangle", "log") {
                    NSWorkspace.shared.open(EventLog.fileURL)
                }
                Spacer()
                chipButton("power", "quit", tint: Theme.faint) {
                    controller.quit()
                }
            }
        }
        .padding(.horizontal, 2)
    }

    private func chipButton(_ icon: String, _ title: String, tint: Color = Theme.dim,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 9))
                Text(title).font(.system(size: 10, design: .monospaced))
            }
        }
        .buttonStyle(ChipStyle(tint: tint))
    }
}

/// Small pill button that actually looks pressable: card fill, hairline
/// stroke, brightens on hover, dims while pressed.
private struct ChipStyle: ButtonStyle {
    var tint: Color
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(hovering ? .white : tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(configuration.isPressed ? Color.white.opacity(0.16)
                      : hovering ? Color.white.opacity(0.08) : Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(hovering ? Color.white.opacity(0.18) : Theme.cardStroke))
            .onHover { hovering = $0 }
    }
}

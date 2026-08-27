import SwiftUI

@main
struct FlytrapApp: App {
    @StateObject private var controller: AlarmController

    init() {
        // Debug helper: `Flytrap --angle` prints the current hinge angle and exits.
        if CommandLine.arguments.contains("--angle") {
            if let angle = LidAngleSensor()?.angle() {
                print("\(angle)")
                exit(0)
            }
            FileHandle.standardError.write(Data("sensor unavailable\n".utf8))
            exit(1)
        }
        _controller = StateObject(wrappedValue: AlarmController())
    }

    var body: some Scene {
        MenuBarExtra {
            FlytrapView(controller: controller)
        } label: {
            MenuBarLabel(controller: controller)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Menu bar label: shield state plus the live hinge angle (protractor mode!).
/// Explicit Image + Text — a SwiftUI `Label` renders icon-only in the menu bar.
private struct MenuBarLabel: View {
    @ObservedObject var controller: AlarmController

    var body: some View {
        switch controller.phase {
        case .disarmed:
            Image(systemName: "shield.slash")
            if controller.sensorAvailable {
                Text("\(Int(controller.angle))°")
            }
        case .waitingForClose:
            Image(systemName: "shield")
            Text("close lid")
        case .armed:
            Image(systemName: "shield.fill")
        case .entryDelay(_, let remaining):
            Image(systemName: "exclamationmark.shield.fill")
            Text("\(remaining)")
        case .alarming:
            Image(systemName: "exclamationmark.shield.fill")
            Text("ALARM")
        }
    }
}

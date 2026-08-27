import AppKit

// Debug helper: `Flytrap --angle` prints the current hinge angle and exits.
if CommandLine.arguments.contains("--angle") {
    if let angle = LidAngleSensor()?.angle() {
        print("\(angle)")
        exit(0)
    }
    FileHandle.standardError.write(Data("sensor unavailable\n".utf8))
    exit(1)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

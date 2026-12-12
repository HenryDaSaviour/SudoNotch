import AppKit

let app = NSApplication.shared

// `SudoNotch --render-corner <out.png>`: draws the corner-menu animation frames to a PNG and exits, without starting the app.
if let i = CommandLine.arguments.firstIndex(of: "--render-corner"), CommandLine.arguments.count > i + 1 {
    MainActor.assumeIsolated { renderCornerFrames(to: CommandLine.arguments[i + 1]) }
    exit(0)
}

// `SudoNotch --check-update [version]`: asks GitHub once, prints the answer and exits, without starting the app.
if let i = CommandLine.arguments.firstIndex(of: "--check-update") {
    let current = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : UpdateChecker.currentVersion
    var finished = false
    UpdateChecker.shared.check(current: current) { finished = true }
    while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    print("this version \(current) -> \(UpdateChecker.shared.state)")
    exit(0)
}

let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(AppSettings.shared.showInDock ? .regular : .accessory)
app.run()

import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(AppSettings.shared.showInDock ? .regular : .accessory)
app.run()

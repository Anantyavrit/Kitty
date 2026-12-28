import AppKit
import KittyCore

let app = NSApplication.shared
let delegate = KittyAppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

import AppKit

let app = NSApplication.shared
let controller = StatusItemController()
app.delegate = controller
app.setActivationPolicy(.accessory)
app.run()

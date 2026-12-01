import AppKit
import GhosttyKit

// libghostty necesita inicializarse antes que nada (allocators, logging, recursos).
if ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv) != GHOSTTY_SUCCESS {
    fputs("ghostty_init falló\n", stderr)
    exit(1)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

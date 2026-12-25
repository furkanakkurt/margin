import AppKit

let app = NSApplication.shared
#if DEBUG || MARGIN_PROFILE
let delegate = DemoRun.delegate(for: CommandLine.arguments) ?? AppDelegate()
#else
let delegate = AppDelegate()
#endif
// Hosted tests build their own workspace. The real one would open the user's vault.
if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil { app.delegate = delegate }
app.setActivationPolicy(.accessory)
app.run()

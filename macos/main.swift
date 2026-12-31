import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let agent = TimelineAgent()
    app.delegate = agent
    withExtendedLifetime(agent) { app.run() }
}

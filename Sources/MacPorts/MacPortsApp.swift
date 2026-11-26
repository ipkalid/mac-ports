import AppKit
import SwiftUI

@main
struct MacPortsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = AppStore.shared

    var body: some Scene {
        MenuBarExtra {
            PopoverView()
                .environment(store)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)

        Window("mac-ports Settings", id: "settings") {
            SettingsView()
                .environment(store)
                .frame(minWidth: 780, minHeight: 540)
        }
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // `pkill`/`kill` send SIGTERM, which skips applicationWillTerminate:
        // close the SSH connections first so no forwards are left behind.
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler {
                MainActor.assumeIsolated { AppStore.shared.shutdown() }
                exit(0)
            }
            src.resume()
            signalSources.append(src)
        }
        Notifier.requestAuthorization()
        MainActor.assumeIsolated { AppStore.shared.start() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppStore.shared.shutdown() }
    }
}

struct MenuBarLabel: View {
    let store: AppStore

    var body: some View {
        let count = store.totalForwarded
        HStack(spacing: 3) {
            Image(systemName: store.anyProblem ? "exclamationmark.triangle" : "arrow.left.arrow.right")
            if store.anyConnected && count > 0 {
                Text("\(count)").monospacedDigit()
            }
        }
        .opacity(store.anyConnected || store.anyProblem ? 1 : 0.55)
        .accessibilityLabel(store.anyConnected ? "mac-ports, \(count) ports forwarded" : "mac-ports, disconnected")
    }
}

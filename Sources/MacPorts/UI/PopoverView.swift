import AppKit
import SwiftUI

struct PopoverView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var filter = ""
    @State private var showIgnored = false

    var body: some View {
        VStack(spacing: 0) {
            if let alias = store.selectedAlias {
                let session = store.session(for: alias)
                header(alias: alias, session: session)
                content(alias: alias, session: session)
                Divider()
                autoForwardRow(alias: alias, session: session)
            } else {
                StateCard(icon: "desktopcomputer", tint: .accentColor,
                          title: "Pick a machine to connect to",
                          message: store.hostAliases.isEmpty
                            ? "No hosts found in ~/.ssh/config. Add one by address."
                            : "mac-ports found \(store.hostAliases.count) hosts in ~/.ssh/config.",
                          code: nil,
                          primary: ("Add host…", { openSettings() }),
                          secondary: nil)
            }
            Divider()
            footer
        }
        .frame(width: 360)
    }

    // MARK: Header

    private func header(alias: String, session: HostSession) -> some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(store.hostAliases, id: \.self) { a in
                    Button {
                        store.selectedAlias = a
                    } label: {
                        let s = store.session(for: a)
                        Label(a, systemImage: s.status.isConnected ? "circle.fill" : "circle")
                    }
                }
                Divider()
                Button("Add host…") { openSettings() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 28, height: 28)
                        .background(Color.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(alias).font(.system(size: 13, weight: .semibold))
                        HStack(spacing: 5) {
                            Circle().fill(statusColor(session.status)).frame(width: 7, height: 7)
                            Text(statusLine(alias: alias, session.status))
                                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .contentShape(Rectangle())
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)

            if session.status.isConnected {
                IconButton(symbol: "arrow.clockwise", help: "Rescan ports") { session.rescan() }
                IconButton(symbol: "power", help: "Disconnect") { session.disconnect() }
            } else if session.isRunning {
                ProgressView().controlSize(.small).frame(width: 32)
            } else {
                Button("Connect") { session.connect() }
                    .buttonStyle(.borderedProminent).controlSize(.regular)
            }
        }
        .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 8)
    }

    private func statusColor(_ s: ConnectionStatus) -> Color {
        switch s {
        case .connected: return .green
        case .connecting: return .yellow
        case .retrying: return .orange
        case .authFailed: return .red
        case .disconnected: return .gray
        }
    }

    private func statusLine(alias: String, _ s: ConnectionStatus) -> String {
        switch s {
        case .connected(let ms): return "Connected · \(store.summary(for: alias)) · \(ms) ms"
        case .connecting: return "Connecting…"
        case .retrying: return "Reconnecting…"
        case .authFailed: return "Sign-in failed"
        case .disconnected: return "Not connected · \(store.summary(for: alias))"
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(alias: String, session: HostSession) -> some View {
        switch session.status {
        case .disconnected:
            StateCard(icon: "bolt.horizontal", tint: .accentColor,
                      title: "Connect to \(alias)",
                      message: "Its listening ports will show up here and forward to the same port on this Mac.",
                      code: nil,
                      primary: ("Connect", { session.connect() }), secondary: nil)
        case .connecting where session.rows.isEmpty:
            VStack(spacing: 10) {
                ProgressView()
                Text("Connecting to \(alias)…").font(.callout).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity).padding(.vertical, 50)
        case .retrying(let message, let detail, let next):
            StateCard(icon: "wifi.exclamationmark", tint: .orange,
                      title: message,
                      message: "Forwards are paused and come back on their own when the connection returns. Next try \(next.formatted(.relative(presentation: .numeric))).",
                      code: detail.isEmpty ? nil : detail,
                      primary: ("Retry now", { session.retryNow() }),
                      secondary: ("Disconnect", { session.disconnect() }))
        case .authFailed(let detail):
            StateCard(icon: "lock", tint: .red,
                      title: "\(alias) refused the sign-in",
                      message: "mac-ports signs in without prompts, using your SSH keys and agent. Make sure `ssh \(alias)` works in Terminal without a password, then try again.",
                      code: detail,
                      primary: ("Try again", { session.retryNow() }),
                      secondary: ("Open Terminal", { openTerminal() }))
        default:
            portList(alias: alias, session: session)
        }
    }

    private func matches(_ r: PortRow) -> Bool {
        let q = filter.trimmed.lowercased()
        return q.isEmpty || "\(r.local)".contains(q) || r.name.lowercased().contains(q) || r.detail.lowercased().contains(q)
    }

    @ViewBuilder
    private func portList(alias: String, session: HostSession) -> some View {
        let rows = session.rows.filter(matches)
        let forwarded = rows.filter { $0.state == .forwarded }
        let attention = rows.filter { if case .conflict = $0.state { return true } else { return false } }
        let off = rows.filter { $0.state == .off }
        let ignored = session.ignoredRows.filter(matches)

        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                TextField("Filter by port or process", text: $filter)
                    .textFieldStyle(.plain).font(.system(size: 12))
            }
            .padding(.horizontal, 9).frame(height: 28)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 12).padding(.bottom, 6)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if rows.isEmpty && ignored.isEmpty {
                        Text(filter.isEmpty ? "No listening ports on \(alias) yet." : "No ports match “\(filter)”.")
                            .font(.callout).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.vertical, 30)
                    }
                    section("Forwarded", forwarded, alias: alias)
                    section("Needs attention", attention, alias: alias)
                    section("Not forwarded", off, alias: alias)
                    if !ignored.isEmpty {
                        Button {
                            withAnimation(.snappy) { showIgnored.toggle() }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .bold))
                                    .rotationEffect(.degrees(showIgnored ? 90 : 0))
                                Text("\(ignored.count) ignored ports (system, editor & ephemeral)")
                                Spacer()
                            }
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .padding(.horizontal, 8).padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if showIgnored {
                            ForEach(ignored) { PortRowView(row: $0, alias: alias) }
                        }
                    }
                }
                .padding(.horizontal, 6).padding(.bottom, 6)
            }
            .frame(maxHeight: 440)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ rows: [PortRow], alias: String) -> some View {
        if !rows.isEmpty {
            HStack {
                Text(title.uppercased())
                Spacer()
                Text("\(rows.count)").monospacedDigit()
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 3)
            ForEach(rows) { PortRowView(row: $0, alias: alias) }
        }
    }

    // MARK: Footer

    private func autoForwardRow(alias: String, session: HostSession) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Auto-forward new ports").font(.system(size: 13, weight: .medium))
                Text("New servers on \(alias) appear here within 3 s")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Auto-forward new ports", isOn: store.binding(alias, \.autoForward))
                .toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var footer: some View {
        HStack(spacing: 4) {
            FooterButton(title: "Settings…", symbol: "gearshape") { openSettings() }
            FooterButton(title: "Quit mac-ports", symbol: nil) { NSApp.terminate(nil) }
        }
        .padding(6)
    }

    private func openSettings() {
        openWindow(id: "settings")
        NSApp.activate()
    }

    private func openTerminal() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
    }
}

// MARK: - Small components

struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 32, height: 32)
                .background(.quaternary.opacity(hover ? 0.9 : 0.5), in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .onHover { hover = $0 }
    }
}

struct FooterButton: View {
    let title: String
    let symbol: String?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.system(size: 12))
            .frame(maxWidth: .infinity).frame(height: 28)
            .background(hover ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct StateCard: View {
    let icon: String
    let tint: Color
    let title: String
    let message: String
    let code: String?
    let primary: (String, () -> Void)
    let secondary: (String, () -> Void)?

    var body: some View {
        VStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 46, height: 46)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 13))
            Text(title).font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.center)
            Text(.init(message)).font(.system(size: 12)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if let code {
                Text(code)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack(spacing: 8) {
                Button(primary.0, action: primary.1).buttonStyle(.borderedProminent)
                if let secondary { Button(secondary.0, action: secondary.1) }
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 26).padding(.vertical, 26)
        .frame(maxWidth: .infinity)
    }
}

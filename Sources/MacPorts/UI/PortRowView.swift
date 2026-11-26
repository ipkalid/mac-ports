import AppKit
import SwiftUI

struct PortRowView: View {
    @Environment(AppStore.self) private var store
    let row: PortRow
    let alias: String
    @State private var hover = false

    private var isOn: Bool { row.state == .forwarded }

    var body: some View {
        HStack(spacing: 10) {
            Text(verbatim: "\(row.local)")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(portColor)
                .frame(width: 54, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(row.detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            trailing
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(hover ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .contextMenu {
            if isOn {
                Button("Open in Browser") { NSWorkspace.shared.open(row.url) }
                Button("Copy localhost:\(row.local)") { copy("localhost:\(row.local)") }
                Button("Copy URL") { copy(row.url.absoluteString) }
            }
            Button("Copy Remote Target (\(row.target))") { copy(row.target) }
        }
    }

    private var portColor: Color {
        switch row.state {
        case .forwarded: return .primary
        case .conflict: return .orange
        default: return .secondary
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch row.state {
        case .forwarded, .off:
            HStack(spacing: 6) {
                if isOn && row.isWeb {
                    Button { NSWorkspace.shared.open(row.url) } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open http://localhost:\(row.local) in your browser")
                    .accessibilityLabel("Open in browser")
                }
                Toggle("Forward port \(row.local)", isOn: Binding(
                    get: { isOn },
                    set: { store.setForward(row, on: $0, alias: alias) }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
        case .conflict(_, _, let suggestion):
            if let s = suggestion {
                Button("Use \(String(s))") { store.remap(row, to: s, alias: alias) }
                    .controlSize(.small)
                    .help("Forward \(alias):\(row.target) to localhost:\(s) instead")
            } else {
                Button("Turn off") { store.setForward(row, on: false, alias: alias) }.controlSize(.small)
            }
        case .ignored:
            Button("Forward") { store.forwardIgnored(row, alias: alias) }
                .controlSize(.small)
                .help("Stop ignoring this port and forward it")
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

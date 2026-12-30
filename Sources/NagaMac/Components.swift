import AppKit
import SwiftUI

/// Extra detail that stays out of the way until someone points at it or clicks it.
struct InfoTip: View {
    let text: String
    @State private var isOpen = false

    init(_ text: String) { self.text = text }

    var body: some View {
        Button { isOpen = true } label: { Image(systemName: "info.circle") }
            .buttonStyle(.plain).foregroundStyle(.secondary).help(text).accessibilityLabel("More information")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                Text(text).font(.callout).fixedSize(horizontal: false, vertical: true).padding(14).frame(width: 280)
            }
    }
}

/// A section title with its explanation behind an info symbol.
struct SectionTitle: View {
    let title: String
    let info: String

    init(_ title: String, info: String) { self.title = title; self.info = info }

    var body: some View { HStack(spacing: 6) { Text(title); InfoTip(info) } }
}

/// One line under the profile bar about something that needs attention.
struct Banner<Actions: View>: View {
    let text: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).lineLimit(2)
            Spacer(minLength: 12)
            actions
        }
        .font(.callout)
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(.orange.opacity(0.1))
    }
}

/// The name and icon of an installed app.
enum InstalledApp {
    static func url(_ id: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }

    static func name(_ id: String) -> String {
        url(id).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id
    }

    static func icon(_ id: String) -> NSImage {
        url(id).map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .application)
    }

    /// Open apps with a window or Dock icon, without this one.
    static var running: [String] {
        Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier))
            .subtracting([Bundle.main.bundleIdentifier ?? ""]).sorted(by: byName)
    }

    static func byName(_ a: String, _ b: String) -> Bool { name(a).localizedCaseInsensitiveCompare(name(b)) == .orderedAscending }
}

struct AppIcon: View {
    let id: String
    var size: CGFloat = 20
    var body: some View { Image(nsImage: InstalledApp.icon(id)).resizable().frame(width: size, height: size).accessibilityLabel(InstalledApp.name(id)) }
}

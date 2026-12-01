import SwiftUI
import AppKit

struct StatusBarNotificationsView: View {
    private static let maximumMessageListHeight: CGFloat = 420

    @ObservedObject var viewModel: MainViewModel
    let appDelegate: AppDelegate
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @State private var hoveredMessageID: Int?
    @State private var hoveringIconMessageIDs: Set<Int> = []
    @State private var messageListHeight = maximumMessageListHeight

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            Divider()

            if viewModel.recentStatusBarMessages.isEmpty {
                Text(L10n.text("statusbar.no_notifications"))
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                ScrollView {
                    messageRows
                        .onGeometryChange(for: CGFloat.self) { geometry in
                            min(geometry.size.height, Self.maximumMessageListHeight)
                        } action: { height in
                            messageListHeight = height
                        }
                }
                .frame(height: messageListHeight)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(12)
        .frame(width: 340)
        .onChange(of: appearsActive, initial: true) { _, isActive in
            if isActive {
                NotificationService.shared.clearDeliveredGotifyNotifications()
            } else {
                hoveredMessageID = nil
                hoveringIconMessageIDs.removeAll()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text(L10n.text("statusbar.recent_notifications"))
                .font(.system(size: 16, weight: .bold))
                .accessibilityAddTraits(.isHeader)

            Spacer()

            Button {
                openMainWindow()
            } label: {
                Label(L10n.text("statusbar.open_main_window"), systemImage: "arrow.up.right.square")
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .help(L10n.text("statusbar.open_main_window"))

            Button {
                NSApp.terminate(nil)
            } label: {
                Label(L10n.text("statusbar.quit"), systemImage: "power")
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .help(L10n.text("statusbar.quit"))
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 6)
    }

    private var messageRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(viewModel.recentStatusBarMessages) { item in
                HStack(alignment: .top, spacing: 10) {
                    ZStack {
                        appIcon(for: item.appID)
                            .onAppear {
                                viewModel.loadIconIfNeeded(for: item.appID)
                            }

                        Button(role: .destructive) {
                            viewModel.deleteMessage(item)
                        } label: {
                            ZStack {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color(nsColor: .controlBackgroundColor))
                                Image(systemName: "trash")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .opacity(hoveringIconMessageIDs.contains(item.id) ? 1 : 0)
                        .allowsHitTesting(hoveringIconMessageIDs.contains(item.id))
                    }
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
                    .onHover { isHovering in
                        if isHovering {
                            hoveringIconMessageIDs.insert(item.id)
                        } else {
                            hoveringIconMessageIDs.remove(item.id)
                        }
                    }

                    Button {
                        openMainWindow(focusing: item.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title.isEmpty ? L10n.text("message.no_title") : item.title)
                                .font(.system(size: 15, weight: .semibold))
                                .lineLimit(1)
                            MarkdownMessageView(
                                message: item.message,
                                fontSize: 14,
                                lineLimit: 3,
                                showsImages: false
                            )
                            .lineLimit(3)
                            .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    hoveredMessageID == item.id ? Color.primary.opacity(0.08) : .clear,
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .contentShape(Rectangle())
                .onHover { isHovering in
                    if isHovering {
                        hoveredMessageID = item.id
                    } else if hoveredMessageID == item.id {
                        hoveredMessageID = nil
                    }
                }
            }
        }
    }

    private func openMainWindow(focusing messageID: Int? = nil) {
        dismiss()
        appDelegate.openMainWindow(using: openWindow) {
            if let messageID {
                viewModel.focusMessage(messageID)
            }
        }
    }

    private func appIcon(for appID: Int?) -> some View {
        Group {
            if let image = viewModel.icon(for: appID) {
                Image(nsImage: image)
                    .resizable()
                    .renderingMode(.original)
                    .interpolation(.high)
                    .antialiased(true)
                    .scaledToFit()
                    .padding(1)
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.gray.opacity(0.18))
                    .overlay {
                        Image(systemName: "bell.badge")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: 28, height: 28)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

struct StatusBarIcon: View {
    @ObservedObject var appDelegate: AppDelegate

    var body: some View {
        let unreadCount = appDelegate.unreadNotificationCount
        Label {
            if unreadCount > 0 {
                Text(unreadCount, format: .number.grouping(.never))
            }
        } icon: {
            icon
        }
        .labelStyle(.titleAndIcon)
        .accessibilityLabel("Gotify")
        .accessibilityValue(unreadCount > 0 ? Text(unreadCount, format: .number) : Text(""))
    }

    private var icon: Image {
        guard let image = Self.templateIcon else {
            return Image(systemName: "bell.badge")
        }
        return Image(nsImage: image)
    }

    private static let templateIcon: NSImage? = {
        guard let image = NSImage(named: "StatusBarIcon")?.copy() as? NSImage else { return nil }
        image.size = NSSize(width: 18, height: 18 * image.size.height / image.size.width)
        image.isTemplate = true
        return image
    }()
}

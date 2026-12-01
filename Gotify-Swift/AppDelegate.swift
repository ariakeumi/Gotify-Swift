import AppKit
import SwiftUI
import Combine
import CoreServices

final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    @Published private(set) var unreadNotificationCount = AppDelegate.forceUnreadPreview ? 1 : 0

    private weak var viewModel: MainViewModel?
    private var windowObservers: [NSObjectProtocol] = []
    private var unreadCountObserver: NSObjectProtocol?
    private static let forceUnreadPreview = ProcessInfo.processInfo.arguments.contains("--preview-unread")
    private let launchedAsLoginItem = AppDelegate.detectLaunchedAsLoginItem()
    private var didSuppressInitialMainWindow = false

    func configure(with viewModel: MainViewModel) {
        self.viewModel = viewModel
        if let window = mainWindow(), window.isVisible {
            viewModel.mainWindowDidOpen()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationService.shared.requestAuthorizationIfNeeded()
        setupUnreadBadgeObserver()
        setupWindowObservers()
        updateActivationPolicyForWindows()
        NotificationService.shared.refreshUnreadCount()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep app running in background when all windows are closed.
        false
    }

    private func setupUnreadBadgeObserver() {
        unreadCountObserver = NotificationCenter.default.addObserver(
            forName: NotificationService.unreadCountDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let unreadCount = notification.object as? Int ?? 0
            guard let self, !Self.forceUnreadPreview,
                  self.unreadNotificationCount != unreadCount else { return }
            self.unreadNotificationCount = unreadCount
        }
    }

    private func setupWindowObservers() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didBecomeMainNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.willCloseNotification
        ]

        windowObservers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let window = notification.object as? NSWindow,
                      window.level == .normal, window.styleMask.contains(.titled) else { return }

                if window.identifier?.rawValue == "main-window" {
                    if notification.name == NSWindow.willCloseNotification {
                        self?.viewModel?.mainWindowWillClose()
                    } else if notification.name == NSWindow.didBecomeKeyNotification
                                || notification.name == NSWindow.didBecomeMainNotification {
                        self?.viewModel?.mainWindowDidOpen()
                    }
                }
                DispatchQueue.main.async {
                    self?.clearNotificationsIfMainWindowForegrounded(notification)
                    self?.updateActivationPolicyForWindows()
                }
            }
        }
    }

    private func updateActivationPolicyForWindows() {
        let hasVisibleNormalWindow = NSApp.windows.contains { window in
            window.isVisible &&
            !window.isMiniaturized &&
            window.level == .normal &&
            window.styleMask.contains(.titled)
        }

        let targetPolicy: NSApplication.ActivationPolicy = hasVisibleNormalWindow ? .regular : .accessory
        if NSApp.activationPolicy() != targetPolicy {
            _ = NSApp.setActivationPolicy(targetPolicy)
        }
        if !hasVisibleNormalWindow {
            NSApp.hide(nil)
        }
    }

    func openMainWindow(using openWindow: OpenWindowAction, completion: (() -> Void)? = nil) {
        _ = NSApp.setActivationPolicy(.regular)

        if mainWindow() == nil {
            openWindow(id: "main")
        }

        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            if let window = self.mainWindow() {
                if window.isMiniaturized {
                    window.deminiaturize(nil)
                }
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
            }
            completion?()
        }
    }

    private func mainWindow() -> NSWindow? {
        NSApp.windows.first(where: { $0.identifier?.rawValue == "main-window" })
    }

    private func clearNotificationsIfMainWindowForegrounded(_ notification: Notification) {
        guard
            let window = notification.object as? NSWindow,
            window.identifier?.rawValue == "main-window"
        else { return }

        if notification.name == NSWindow.didBecomeKeyNotification || notification.name == NSWindow.didBecomeMainNotification {
            NotificationService.shared.clearDeliveredGotifyNotifications()
        }
    }

    func configureMainWindow(_ window: NSWindow?) {
        guard let window else { return }
        window.identifier = NSUserInterfaceItemIdentifier("main-window")

        guard launchedAsLoginItem, !didSuppressInitialMainWindow else { return }
        didSuppressInitialMainWindow = true

        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window else { return }
            window.orderOut(nil)
            window.close()
            self.updateActivationPolicyForWindows()
        }
    }

    private static func detectLaunchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
    }

    deinit {
        let center = NotificationCenter.default
        for observer in windowObservers {
            center.removeObserver(observer)
        }
        if let unreadCountObserver {
            center.removeObserver(unreadCountObserver)
        }
    }
}

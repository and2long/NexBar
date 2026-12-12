import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let statusBarRenderer = StatusBarMonitorRenderer()
    private var popover: NSPopover!
    private var cleanerWindow: NSWindow?

    private let settings = AppSettings()
    private var monitor: SystemMonitor!
    private var cleanerStore: DiskCleanerStore!
    private var tabRouter = PopoverTabRouter()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        monitor = SystemMonitor(settings: settings)
        cleanerStore = DiskCleanerStore(settings: settings) { [weak self] in
            self?.monitor.refreshDiskNow()
        }

        setupStatusItem()
        setupPopover()

        monitor.onMetricsUpdated = { [weak self] in
            self?.refreshStatusBarView()
        }
        settings.onStatusBarConfigChanged = { [weak self] in
            self?.refreshStatusBarView()
        }

        monitor.start()
        refreshStatusBarView()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor?.stop()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem.button {
            button.title = ""
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    private func setupPopover() {
        let popover = NSPopover()
        popover.contentSize = NSSize(width: 328, height: 524)
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let rootView = MainPopoverView(
            monitor: monitor,
            settings: settings,
            tabRouter: tabRouter,
            onOpenActivityMonitor: { [weak self] in
                self?.openActivityMonitor()
            },
            onOpenCleanerWindow: { [weak self] in
                self?.openCleanerWindow(autoScan: true)
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )

        popover.contentViewController = NSHostingController(rootView: rootView)
        self.popover = popover
    }

    private func openActivityMonitor() {
        if popover.isShown {
            popover.performClose(nil)
        }

        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor")
            ?? URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: config)
    }

    private func openCleanerWindow(autoScan: Bool) {
        if popover.isShown {
            popover.performClose(nil)
        }

        monitor.refreshDiskNow()

        if cleanerWindow == nil {
            let contentView = DiskCleanerWindowView(
                monitor: monitor,
                cleanerStore: cleanerStore,
                settings: settings
            )
            let hostingController = NSHostingController(rootView: contentView)

            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 920, height: 620),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "NexBar 磁盘空间清理"
            window.minSize = NSSize(width: 820, height: 540)
            window.contentViewController = hostingController
            window.setContentSize(NSSize(width: 920, height: 620))
            window.isReleasedWhenClosed = false
            window.center()
            self.cleanerWindow = window
        }

        NSApp.activate(ignoringOtherApps: true)
        cleanerWindow?.makeKeyAndOrderFront(nil)

        if autoScan && cleanerStore.lastScannedAt == nil && !cleanerStore.isScanning {
            cleanerStore.scan()
        }
    }

    private func refreshStatusBarView() {
        guard let button = statusItem?.button else { return }
        button.image = statusBarRenderer.renderTemplateImage(
            cpuUsage: monitor.cpu.totalUsage,
            uploadRate: monitor.network.uploadBytesPerSec,
            downloadRate: monitor.network.downloadBytesPerSec,
            showCPU: settings.showCPUInStatusBar,
            showNetwork: settings.showNetworkInStatusBar
        )
    }

    @objc private func handleStatusItemClick(_ sender: AnyObject?) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }

        if event.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            monitor.refreshDiskNow()
            settings.refreshLaunchAtLoginStatus()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func showContextMenu() {
        if popover.isShown {
            popover.performClose(nil)
        }

        let menu = NSMenu()
        let openItem = NSMenuItem(title: "打开 NexBar", action: #selector(openFromMenu), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let scanItem = NSMenuItem(title: "打开磁盘空间清理", action: #selector(openAndScanFromMenu), keyEquivalent: "")
        scanItem.target = self
        menu.addItem(scanItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 NexBar", action: #selector(quitFromMenu), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openFromMenu() {
        togglePopover()
    }

    @objc private func openAndScanFromMenu() {
        openCleanerWindow(autoScan: true)
        if !cleanerStore.isScanning {
            cleanerStore.scan()
        }
    }

    @objc private func quitFromMenu() {
        NSApp.terminate(nil)
    }
}

import AppKit
import ApplicationServices
import ServiceManagement

@main
struct PuckMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let status = StatusMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        status.install()
        CompanionServer.shared.onChange = { [weak self] in
            self?.status.refresh()
        }
        CompanionServer.shared.start()
        MacUpdater.shared.onChange = { [weak self] in
            self?.status.refresh()
        }
        MacUpdater.shared.start()
        if !AXIsProcessTrusted() {
            promptForControl()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        status.remove()
    }
}

func promptForControl() {
    let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    let options = [key: true] as CFDictionary
    AXIsProcessTrustedWithOptions(options)
}

enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        if enabled {
            if service.status != .enabled {
                try service.register()
            }
        } else if service.status == .enabled || service.status == .requiresApproval {
            try service.unregister()
        }
    }
}

final class StatusMenu: NSObject, NSMenuDelegate {
    private var item: NSStatusItem?

    func install() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = MenuMark.image()
        item.button?.imageScaling = .scaleProportionallyDown
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.item = item
        refresh()
    }

    func remove() {
        if let item {
            NSStatusBar.system.removeStatusItem(item)
        }
        item = nil
    }

    func refresh() {
        item?.menu?.update()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let title = NSMenuItem(title: "Puck", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)

        let status: String
        if CompanionServer.shared.listening {
            status = "Listening on port \(CompanionServer.port)"
        } else {
            status = CompanionServer.shared.problem ?? "Starting…"
        }
        let statusItem = NSMenuItem(title: status, action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)

        menu.addItem(.separator())
        let code = PairingCode.current
        let codeItem = NSMenuItem(title: "Code \(code)", action: nil, keyEquivalent: "")
        codeItem.isEnabled = false
        menu.addItem(codeItem)
        menu.addItem(item("Copy Code", action: #selector(copyCode)))

        let addresses = LocalAddresses.current()
        if !addresses.isEmpty {
            menu.addItem(.separator())
            for address in addresses {
                let row = NSMenuItem(title: "Copy \(address)", action: #selector(copyAddress(_:)), keyEquivalent: "")
                row.target = self
                row.representedObject = address
                menu.addItem(row)
            }
        }

        menu.addItem(.separator())
        if MacUpdater.shared.installing {
            let updating = NSMenuItem(title: "Installing…", action: nil, keyEquivalent: "")
            updating.isEnabled = false
            menu.addItem(updating)
        } else if let offer = MacUpdater.shared.offer {
            menu.addItem(item("Update to \(offer.version)", action: #selector(installUpdate)))
        }
        if !AXIsProcessTrusted() {
            menu.addItem(item("Allow Puck to control this Mac", action: #selector(allowControl)))
        }
        let login = item("Open at Login", action: #selector(toggleLogin))
        login.state = LoginItem.isEnabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        let quit = item("Quit Puck", action: #selector(quit))
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    private func item(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func copyCode() {
        copy(PairingCode.current)
    }

    @objc private func copyAddress(_ sender: NSMenuItem) {
        guard let address = sender.representedObject as? String else { return }
        copy(address)
    }

    @objc private func installUpdate() {
        MacUpdater.shared.confirmAndInstall()
    }

    @objc private func allowControl() {
        promptForControl()
    }

    @objc private func toggleLogin() {
        try? LoginItem.setEnabled(!LoginItem.isEnabled)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

enum MenuMark {
    static func image() -> NSImage {
        let side: CGFloat = 18
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { rect in
            let path = NSBezierPath()
            path.move(to: NSPoint(x: side * 0.22, y: side * 0.12))
            path.line(to: NSPoint(x: side * 0.22, y: side * 0.82))
            path.line(to: NSPoint(x: side * 0.42, y: side * 0.64))
            path.line(to: NSPoint(x: side * 0.56, y: side * 0.88))
            path.line(to: NSPoint(x: side * 0.70, y: side * 0.80))
            path.line(to: NSPoint(x: side * 0.54, y: side * 0.56))
            path.line(to: NSPoint(x: side * 0.78, y: side * 0.56))
            path.close()
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

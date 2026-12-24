import SwiftUI
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let monitor = Monitor()
    private let settings = Settings.shared
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var bag = Set<AnyCancellable>()
    /// Fermeture en cours (≈ 0,5 s d'animation, pendant laquelle `isShown` reste vrai) : heure de début, et réouverture demandée entre-temps.
    private var closingSince: TimeInterval?
    private var reopen = false

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = shortcutsMenu()

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = item.button {
            b.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            b.target = self
            b.action = #selector(clicked)
            b.sendAction(on: [.leftMouseDown, .rightMouseUp]) // à l'appui, comme les menus : voir clicked(_:)
        }

        popover.behavior = .transient
        popover.delegate = self

        // Seulement ce que le titre affiche : une mise à jour par mesure.
        monitor.$reading.map { _ in }.merge(with: monitor.$pressure.map { _ in }, settings.objectWillChange)
            .receive(on: DispatchQueue.main) // après la mise à jour des valeurs
            .sink { [weak self] _ in self?.updateTitle() }
            .store(in: &bag)
        updateTitle()

        if ProcessInfo.processInfo.environment["HOTPLUS_APPEARANCE"] == "light" { NSApp.appearance = NSAppearance(named: .aqua) }
        // Aide aux captures : HOTPLUS_OPEN=popover|about|settings ouvre directement la fenêtre.
        if let o = ProcessInfo.processInfo.environment["HOTPLUS_OPEN"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                switch o {
                case "about": self?.showAbout()
                case "settings": self?.showSettings()
                default: if let b = self?.item.button { self?.clicked(b) }
                }
                // HOTPLUS_TOP=cpu|ram ouvre aussi la page Top 5.
                if let t = ProcessInfo.processInfo.environment["HOTPLUS_TOP"], let m = self?.monitor {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { withAnimation(.easeInOut(duration: 0.3)) { m.topPage = t == "ram" ? .ram : .cpu } }
                }
            }
        }

        settings.$language.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.settingsWindow?.title = self?.settings.t(.settingsTitle) ?? ""
            self?.aboutWindow?.title = self?.settings.t(.aboutTitle) ?? ""
        }.store(in: &bag)
    }

    /// Menu jamais affiché (app sans Dock), mais nécessaire pour que ⌘W, ⌘, et ⌘Q marchent dans les fenêtres.
    private func shortcutsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: settings.t(.settings), action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(withTitle: settings.t(.quit), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let main = NSMenu(), root = NSMenuItem()
        root.submenu = menu
        main.addItem(root)
        return main
    }

    /// « Lancer au démarrage » a pu changer dans les Réglages Système.
    func applicationDidBecomeActive(_ n: Notification) { settings.refreshLaunchAtLogin() }

    private func updateTitle() {
        guard let b = item.button else { return }
        let value: String, icon: NSImage
        if let r = monitor.reading, let l = monitor.level {
            value = settings.format(r.max)
            icon = l.icon(size: 18)
        } else {
            value = "—"
            icon = monitor.pressure.icon(size: 18)
        }
        let text: String
        switch settings.barStyle {
        case .iconAndTemp: text = " " + value; b.image = icon; b.imagePosition = .imageLeft
        case .tempOnly: text = value; b.image = nil; b.imagePosition = .noImage
        case .iconOnly: text = ""; b.image = icon; b.imagePosition = .imageOnly
        }
        if b.title != text { b.title = text }
        if ProcessInfo.processInfo.environment["HOTPLUS_LOG"] != nil { print("mode: \(settings.barStyle.rawValue) title: '\(text)' image: \(b.image != nil)"); fflush(stdout) }
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            reopen = false
            popover.performClose(nil)
            let menu = NSMenu()
            menu.addItem(withTitle: settings.t(.about), action: #selector(showAbout), keyEquivalent: "").target = self
            menu.addItem(withTitle: settings.t(.settings), action: #selector(showSettings), keyEquivalent: ",").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: settings.t(.quit), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            item.menu = menu
            sender.performClick(nil)
            item.menu = nil
        } else if let since = closingSince {
            // Un appui antérieur au début de la fermeture est celui qui l'a déclenchée : on ne rouvre pas.
            if let e = NSApp.currentEvent, e.type == .leftMouseDown, e.timestamp <= since { return }
            reopen.toggle()
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            openPopover()
        }
    }

    private func openPopover() {
        guard let b = item.button, !popover.isShown else { return }
        monitor.watchApps = true
        // Contenu créé à l'ouverture et retiré à la fermeture : gardé, il se redessinerait à chaque mesure, bulle fermée.
        let view = PopoverView(monitor: monitor) { [weak self] h in
            DispatchQueue.main.async { self?.resizePopover(h) } // hors de la mise à jour SwiftUI
        }
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [] // la taille de la bulle est fixée ici, pas par SwiftUI
        popover.contentViewController = host
        // Taille connue avant l'ouverture : la bulle s'ouvre centrée sous l'icône.
        resizePopover(NSHostingController(rootView: view.mainPage).sizeThatFits(in: NSSize(width: PopoverView.width, height: 2000)).height)
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func resizePopover(_ height: CGFloat) {
        let size = NSSize(width: PopoverView.width, height: height.rounded(.up))
        if height > 0, popover.contentSize != size { popover.contentSize = size }
    }

    @objc private func showSettings() {
        settings.refreshLaunchAtLogin()
        settingsWindow = show(settingsWindow, title: settings.t(.settingsTitle), view: SettingsView())
    }

    @objc private func showAbout() {
        aboutWindow = show(aboutWindow, title: settings.t(.aboutTitle), view: AboutView())
    }

    private func show<V: View>(_ existing: NSWindow?, title: String, view: V) -> NSWindow {
        let w = existing ?? {
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            return w
        }()
        w.title = title
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        return w
    }
}

extension AppDelegate: NSPopoverDelegate {
    func popoverWillClose(_ notification: Notification) { closingSince = ProcessInfo.processInfo.systemUptime }

    func popoverDidClose(_ notification: Notification) {
        closingSince = nil
        popover.contentViewController = nil
        monitor.watchApps = false
        guard reopen else { return }
        reopen = false
        DispatchQueue.main.async { [weak self] in self?.openPopover() }
    }
}

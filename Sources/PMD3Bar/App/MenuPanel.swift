import AppKit
import SwiftUI
import PMD3BarCore

/// The menu bar icon and its panel. The panel replaced SwiftUI's MenuBarExtra: that window lost its
/// rounded corners whenever it shrank (collapsing Settings), and its shape could not be fixed from
/// the app. This one is a borderless, transparent panel that draws its own rounded background, so
/// it keeps its corners at any size.
@MainActor
final class MenuPanelController: NSObject, NSWindowDelegate {
    static let shared = MenuPanelController()

    private static let cornerRadius: CGFloat = 12
    /// Gap between the menu bar and the top of the panel.
    private static let gap: CGFloat = 5

    private var model: AppModel!
    private var statusItem: NSStatusItem!
    private var panel: MenuPanel!
    private var hosting: NSHostingController<AnyView>!
    private var monitors: [Any] = []
    /// A new identity for the menu content on each opening, so it appears afresh (its `.task` runs
    /// again), as it did in MenuBarExtra.
    private var openCount = 0

    var isShown: Bool { panel?.isVisible ?? false }

    func install(model: AppModel) {
        guard statusItem == nil else { return }
        self.model = model

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(toggle)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.setAccessibilityLabel("PhoneDeck")
        }
        updateIcon()

        hosting = NSHostingController(rootView: content())
        hosting.sizingOptions = [.preferredContentSize]
        panel = MenuPanel(contentViewController: hosting)
        panel.delegate = self
    }

    // MARK: Icon

    /// Redraws the icon whenever the state it depends on changes.
    private func updateIcon() {
        withObservationTracking {
            statusItem.button?.image = MenuBarIcon.image(iconState)
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.updateIcon() }
        }
    }

    private var iconState: MenuBarIcon.State {
        if !model.activeSessions.isEmpty { return .mirroring }
        return model.devices.contains(where: \.reachable) ? .idle : .noDevice
    }

    // MARK: Show / hide

    @objc func toggle() {
        isShown ? close() : show()
    }

    func show() {
        openCount += 1
        hosting.rootView = content()
        hosting.view.layoutSubtreeIfNeeded()
        panel.setContentSize(hosting.view.fittingSize)
        reposition()
        panel.makeKeyAndOrderFront(nil)
        statusItem.button?.highlight(true)
        installMonitors()
    }

    func close() {
        guard isShown else { return }
        panel.orderOut(nil)
        statusItem.button?.highlight(false)
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    private func content() -> AnyView {
        AnyView(
            MenuView(model: model)
                .background(PanelBackground(cornerRadius: Self.cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                )
                .id(openCount)
        )
    }

    /// Top edge just below the icon, centred on it, kept inside the screen.
    private func reposition() {
        let size = panel.frame.size
        guard let button = statusItem.button, let buttonWindow = button.window, let screen = buttonWindow.screen else {
            // Icon not on screen (hidden by a crowded menu bar): top-right corner of the main screen.
            guard let visible = NSScreen.main?.visibleFrame else { return }
            panel.setFrame(NSRect(x: visible.maxX - size.width - 8, y: visible.maxY - Self.gap - size.height,
                                  width: size.width, height: size.height), display: true)
            return
        }
        let iconFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = screen.visibleFrame
        let x = min(max(iconFrame.midX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        let top = iconFrame.minY - Self.gap
        panel.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true)
    }

    /// Closes on a click outside the panel (in other apps or in this app's windows) and on Escape.
    private func installMonitors() {
        guard monitors.isEmpty else { return }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown], handler: { [weak self] event in
            let type = event.type, windowNumber = event.windowNumber
            let keyCode = type == .keyDown ? event.keyCode : 0
            let consumed = MainActor.assumeIsolated {
                self?.handleLocalEvent(type: type, keyCode: keyCode, windowNumber: windowNumber) ?? false
            }
            return consumed ? nil : event
        }) {
            monitors.append(local)
        }
    }

    /// True when the event is used up (Escape closing the panel).
    private func handleLocalEvent(type: NSEvent.EventType, keyCode: UInt16, windowNumber: Int) -> Bool {
        if type == .keyDown {
            guard keyCode == 53, windowNumber == panel.windowNumber else { return false }
            close()
            return true
        }
        // Clicks on the icon go to `toggle`.
        if windowNumber != panel.windowNumber, windowNumber != statusItem.button?.window?.windowNumber { close() }
        return false
    }

    // MARK: NSWindowDelegate

    /// The content grew or shrank: keep the top edge under the icon.
    func windowDidResize(_ notification: Notification) {
        guard isShown else { return }
        reposition()
        panel.invalidateShadow()
    }

    /// Another window took the focus (a mirror window opened from the menu, an alert).
    func windowDidResignKey(_ notification: Notification) {
        close()
    }
}

/// Borderless and transparent, so only the rounded background shows; can become key so the
/// text fields in Settings take typing.
private final class MenuPanel: NSPanel {
    init(contentViewController: NSViewController) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: 200),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        self.contentViewController = contentViewController
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Menu material blurred from behind the window, masked to a rounded rectangle with continuous
/// corners. The mask stretches with the panel, so the corners stay at any size.
private struct PanelBackground: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .menu
        view.blendingMode = .behindWindow
        view.state = .active
        view.maskImage = Self.mask(radius: cornerRadius)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}

    private static func mask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

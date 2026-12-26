import AppKit
import MonitorCore
import SwiftUI

struct NotchMessage: Equatable {
    let title, body, icon: String
    let isWarning: Bool
    let action: () -> Void

    static func == (a: Self, b: Self) -> Bool { a.title == b.title && a.body == b.body }
}

@MainActor @Observable
final class NotchModel {
    enum State: Equatable { case rest, hover, message(NotchMessage), open }

    fileprivate(set) var state = State.rest
    /// Width of the camera area and height of the menu bar.
    fileprivate(set) var notch = CGSize.zero

    static let openWidth = contentWidth + 64
    /// Seconds.
    static let slide = 0.35
    var restWidth: CGFloat { notch.width + 136 }
}

/// A window over the notch. It is only as tall as what it shows, and what isn't drawn lets clicks through.
@MainActor
final class NotchController {
    private let store: Store
    private let model = NotchModel()
    private let panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    /// Never seen: macOS keeps it out of full-screen apps, which is how we know that one is in front.
    private let probe = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private var isFullScreen = false
    private var pointerMoves: Any?
    private var spaceObserver: (any NSObjectProtocol)?
    private var pending: Task<Void, Never>?
    /// Apart from `pending`, so a pointer that comes back doesn't stop the window from shrinking.
    private var closing: Task<Void, Never>?
    private var outsideClicks: Any?
    var onOpen: (() -> Void)?

    init(store: Store, menu: @escaping () -> NSMenu, content: some View) {
        self.store = store
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        probe.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        probe.alphaValue = 0
        probe.ignoresMouseEvents = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        // Always black, like the notch itself.
        panel.appearance = NSAppearance(named: .darkAqua)
        let view = NotchHostingView(rootView: AnyView(NotchView(store: store, model: model, open: { [weak self] in self?.click() }, content: AnyView(content))))
        view.sizingOptions = []
        view.isOpen = { [model] in model.state == .open }
        view.pointerWidth = { [model] in model.restWidth }
        view.onPointer = { [weak self] in self?.pointerMoved(isInside: $0) }
        view.onClick = { [weak self] in self?.click() }
        view.makeMenu = menu
        panel.contentView = view
        panel.isOpen = { [model] in model.state == .open }
        panel.onClose = { [weak self] in self?.close() }
    }

    static var screen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 && $0.auxiliaryTopLeftArea != nil && $0.auxiliaryTopRightArea != nil }
    }

    /// False in full-screen apps too, unless their menu bar is out.
    var isVisible: Bool { panel.isVisible && panel.occlusionState.contains(.visible) }

    func show(_ isShown: Bool) {
        guard isShown, let screen = Self.screen, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else {
            close()
            store.isGlancing = false
            follow(fullScreen: false)
            if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
            spaceObserver = nil
            probe.orderOut(nil)
            return panel.orderOut(nil)
        }
        model.notch = CGSize(width: right.minX - left.maxX, height: max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY))
        fit(model.state)
        probe.orderFrontRegardless()
        if spaceObserver == nil {
            spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.spaceChanged() }
            }
        }
        spaceChanged()
    }

    // MARK: Full screen

    private func spaceChanged() {
        follow(fullScreen: !probe.isOnActiveSpace)
        if !isFullScreen { panel.orderFrontRegardless() } else if !isPointerAtTop { hide() }
    }

    /// In a full-screen app the notch comes and goes with the menu bar, which macOS shows when the pointer touches the top.
    private func follow(fullScreen: Bool) {
        isFullScreen = fullScreen
        if let pointerMoves, !fullScreen {
            NSEvent.removeMonitor(pointerMoves)
            self.pointerMoves = nil
        }
        guard fullScreen, pointerMoves == nil else { return }
        pointerMoves = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in self?.followPointer() }
    }

    private func followPointer() {
        guard isFullScreen, let screen = Self.screen else { return }
        let pointer = NSEvent.mouseLocation
        if !panel.isVisible {
            guard pointer.y >= screen.frame.maxY - 2, screen.frame.minX...screen.frame.maxX ~= pointer.x else { return }
            fit(model.state)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.25; panel.animator().alphaValue = 1 }
        } else if model.state == .rest, !isPointerAtTop { hide() }
    }

    private var isPointerAtTop: Bool {
        guard let screen = Self.screen else { return false }
        return NSEvent.mouseLocation.y >= screen.frame.maxY - model.notch.height && screen.frame.minX...screen.frame.maxX ~= NSEvent.mouseLocation.x
    }

    private func hide() {
        close()
        panel.orderOut(nil)
        panel.alphaValue = 1
    }

    /// False when it can't be shown now, so the caller can use a notification instead.
    func say(_ message: NotchMessage) -> Bool {
        guard isVisible, model.state == .rest || model.state == .hover else { return false }
        change(to: .message(message))
        AccessibilityNotification.Announcement("\(message.title). \(message.body)").post()
        collapse(after: .seconds(5))
        return true
    }

    func close() {
        guard model.state == .open else { return }
        store.open(nil)
        change(to: .rest)
    }

    private func click() {
        if case .message(let message) = model.state {
            change(to: .rest)
            return message.action()
        }
        open()
    }

    func open() {
        guard isVisible, model.state != .open else { return }
        onOpen?()
        change(to: .open)
        panel.makeKey()
    }

    private func pointerMoved(isInside: Bool) {
        switch model.state {
        case .rest where isInside:
            pending?.cancel()
            // Passing by on the way to a menu shouldn't open it.
            pending = Task {
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled, model.state == .rest { change(to: .hover) }
            }
        case .rest: pending?.cancel()
        case .hover, .message: if isInside { pending?.cancel() } else { collapse(after: .milliseconds(250)) }
        case .open: break
        }
    }

    private func collapse(after wait: Duration) {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: wait)
            if !Task.isCancelled, model.state != .open { change(to: .rest) }
        }
    }

    private func change(to state: NotchModel.State) {
        pending?.cancel()
        closing?.cancel()
        let grows = size(state).height > size(model.state).height
        // Before the state changes, or the window's growth is animated too and the shape jumps.
        if grows { fit(state) }
        model.state = state
        // The temperature stays until the line has slid away.
        if state != .rest { store.isGlancing = state == .hover }
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = state != .open ? nil : NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.close() }
        if grows { return }
        // The window waits for the animation, or the shape would be cut off.
        closing = Task {
            try? await Task.sleep(for: .seconds(NotchModel.slide + 0.05))
            if !Task.isCancelled { closed() }
        }
    }

    private func closed() {
        fit(model.state)
        guard model.state == .rest else { return }
        store.isGlancing = false
        if isFullScreen, !isPointerAtTop { return hide() }
        // Only hiding a window gives the keyboard back to the app the user was in.
        if panel.isKeyWindow {
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }

    private func size(_ state: NotchModel.State) -> CGSize {
        // Always as wide as when open: a window that moves sideways makes the slide jump.
        let width = NotchModel.openWidth, height = model.notch.height
        return switch state {
        case .rest: CGSize(width: width, height: height)
        case .hover: CGSize(width: width, height: height + NotchView.lineHeight)
        case .message: CGSize(width: width, height: height + NotchView.messageHeight)
        case .open: CGSize(width: width, height: Self.screen?.visibleFrame.height ?? 800)
        }
    }

    private func fit(_ state: NotchModel.State) {
        guard let screen = Self.screen, let left = screen.auxiliaryTopLeftArea else { return }
        let size = size(state), middle = left.maxX + model.notch.width / 2
        panel.setFrame(NSRect(x: (middle - size.width / 2).rounded(), y: screen.frame.maxY - size.height, width: size.width, height: size.height), display: true)
    }
}

private final class NotchPanel: NSPanel {
    var onClose: (() -> Void)?

    var isOpen: () -> Bool = { false }
    /// Otherwise a click on the small shape would take the keyboard away.
    override var canBecomeKey: Bool { isOpen() }
    /// macOS would move it below the menu bar.
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
    override func cancelOperation(_ sender: Any?) { onClose?() }
    override func resignKey() {
        super.resignKey()
        onClose?()
    }
}

private final class NotchHostingView: NSHostingView<AnyView> {
    var isOpen: () -> Bool = { false }
    var pointerWidth: () -> CGFloat = { 0 }
    var onPointer: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    var makeMenu: (() -> NSMenu)?
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        // SwiftUI's own hover only works in the active app.
        let area = NSTrackingArea(rect: bounds.insetBy(dx: (bounds.width - pointerWidth()) / 2, dy: 0), options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === tracking { onPointer?(true) } else { super.mouseEntered(with: event) }
    }

    override func mouseExited(with event: NSEvent) {
        if event.trackingArea === tracking { onPointer?(false) } else { super.mouseExited(with: event) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { isOpen() ? super.hitTest(point) : self }

    override func mouseDown(with event: NSEvent) {
        if isOpen() { return super.mouseDown(with: event) }
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        onClick?()
    }

    override func rightMouseDown(with event: NSEvent) {
        if isOpen() { return super.rightMouseDown(with: event) }
        if let menu = makeMenu?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
}

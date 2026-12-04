import SwiftUI
import AppKit

struct PopupAction {
    let title: String?
    var selected = false
    var enabled = true
    var alternate = false
    var modifierMask: NSEvent.ModifierFlags = []
    var submenuBuilder: (() -> NSMenu)?
    let perform: () -> Void

    init(_ title: String, selected: Bool = false, enabled: Bool = true, alternate: Bool = false,
         modifierMask: NSEvent.ModifierFlags = [], perform: @escaping () -> Void) {
        self.title = title
        self.selected = selected
        self.enabled = enabled
        self.alternate = alternate
        self.modifierMask = modifierMask
        self.perform = perform
    }
    private init(title: String?, submenuBuilder: (() -> NSMenu)? = nil) {
        self.title = title
        self.submenuBuilder = submenuBuilder
        perform = {}
    }
    static var separator: PopupAction { PopupAction(title: nil) }
    static func submenu(_ title: String, build: @escaping () -> NSMenu) -> PopupAction {
        PopupAction(title: title, submenuBuilder: build)
    }
}

/// SwiftUI draws the complete control; AppKit supplies the accessible popup.
/// Native Menu styling otherwise replaces custom labels on newer macOS releases.
struct PopupButton<Label: View>: View {
    @ObservedObject private var appearance = AppearanceSettings.shared
    let actions: [PopupAction]
    var menuBuilder: (() -> NSMenu)?
    var chevron = true
    var chipActive: Bool?
    var emphasized = false
    var toolbarControl = false
    var floatingRadius: CGFloat?
    var floatingElevated = false
    @ViewBuilder let label: () -> Label
    @StateObject private var anchor = PopupAnchor()

    init(actions: [PopupAction], chevron: Bool = true, chipActive: Bool? = nil, emphasized: Bool = false,
         toolbarControl: Bool = false, floatingRadius: CGFloat? = nil, floatingElevated: Bool = false,
         @ViewBuilder label: @escaping () -> Label) {
        self.actions = actions
        self.menuBuilder = nil
        self.chevron = chevron
        self.chipActive = chipActive
        self.emphasized = emphasized
        self.toolbarControl = toolbarControl
        self.floatingRadius = floatingRadius
        self.floatingElevated = floatingElevated
        self.label = label
    }

    init(menuBuilder: @escaping () -> NSMenu, chevron: Bool = true, floatingRadius: CGFloat? = nil,
         floatingElevated: Bool = false, @ViewBuilder label: @escaping () -> Label) {
        self.actions = []
        self.menuBuilder = menuBuilder
        self.chevron = chevron
        self.chipActive = nil
        self.emphasized = false
        self.toolbarControl = false
        self.floatingRadius = floatingRadius
        self.floatingElevated = floatingElevated
        self.label = label
    }

    private var isChipHighlighted: Bool {
        emphasized || (chipActive == true)
    }

    var body: some View {
        styledButton {
            Button {
                guard let view = anchor.view else { return }
                let menu = buildMenu()
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.maxY + 4), in: view)
            } label: {
                content
            }
        }
        .background(PopupAnchorView(anchor: anchor))
    }

    @ViewBuilder
    private func styledButton<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if chipActive != nil {
            content().buttonStyle(FilterChipButtonStyle(active: isChipHighlighted))
        } else if let floatingRadius {
            content().buttonStyle(FloatingButtonStyle(radius: floatingRadius, elevated: floatingElevated))
        } else {
            content().buttonStyle(WindowToolbarButtonStyle(compact: toolbarControl))
        }
    }

    private func buildMenu() -> NSMenu {
        if let menuBuilder { return menuBuilder() }
        let menu = NSMenu()
        for action in actions {
            guard let title = action.title else { menu.addItem(.separator()); continue }
            if let submenuBuilder = action.submenuBuilder {
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.isEnabled = action.enabled
                item.submenu = submenuBuilder()
                menu.addItem(item)
                continue
            }
            let item = ClosureMenuItem(title: title, perform: action.perform)
            item.state = action.selected ? .on : .off
            item.isEnabled = action.enabled
            item.isAlternate = action.alternate
            item.keyEquivalentModifierMask = action.modifierMask
            menu.addItem(item)
        }
        menu.autoenablesItems = false
        return menu
    }

    private var content: some View {
        Group {
            if floatingRadius != nil {
                HStack(spacing: 6) {
                    label()
                    if chevron { Image(systemName: "chevron.down").font(.system(size: AppAppearance.scaled(9), weight: .semibold)).foregroundStyle(AppAppearance.muted) }
                }.frame(maxWidth: .infinity).contentShape(Rectangle())
            } else {
                HStack(spacing: 5) {
                    label()
                    if chevron {
                        Image(systemName: "chevron.down")
                            .font(.system(size: AppAppearance.scaled(8.5), weight: .semibold))
                            .foregroundStyle(isChipHighlighted ? AppAppearance.onAccent.opacity(0.85) : AppAppearance.muted)
                    }
                }.fixedSize().contentShape(Rectangle())
            }
        }
    }
}

private final class PopupAnchor: ObservableObject { weak var view: NSView? }

private struct PopupAnchorView: NSViewRepresentable {
    let anchor: PopupAnchor
    func makeNSView(context: Context) -> NSView {
        let view = FlippedAnchorView()
        anchor.view = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
}

private final class FlippedAnchorView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class ClosureMenuItem: NSMenuItem {
    private let perform: () -> Void
    init(title: String, perform: @escaping () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func invoke() { perform() }
}

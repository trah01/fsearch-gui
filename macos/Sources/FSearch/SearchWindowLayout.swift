import AppKit
import SwiftUI

enum SearchWindowLayout {
    static let sidebarMinWidth: CGFloat = 170
    static let sidebarMaxWidth: CGFloat = 340
    static let inspectorMinWidth: CGFloat = 240
    static let inspectorMaxWidth: CGFloat = 460
    static let contentMinWidth: CGFloat = 480

    static func defaultSidebarWidth(for width: CGFloat) -> CGFloat {
        clamp(width < 1100 ? 208 : min(260, width * 0.19), min: sidebarMinWidth, max: sidebarMaxWidth)
    }

    static func defaultInspectorWidth(for width: CGFloat) -> CGFloat {
        clamp(width < 1250 ? 264 : min(332, width * 0.23), min: inspectorMinWidth, max: inspectorMaxWidth)
    }

    static func resolve(
        totalWidth: CGFloat,
        showSidebar: Bool,
        storedSidebar: Double,
        showInspector: Bool,
        storedInspector: Double
    ) -> (sidebar: CGFloat, inspector: CGFloat) {
        var sidebar = showSidebar
            ? clamp(storedSidebar > 0 ? CGFloat(storedSidebar) : defaultSidebarWidth(for: totalWidth), min: sidebarMinWidth, max: sidebarMaxWidth)
            : 0
        var inspector = showInspector
            ? clamp(storedInspector > 0 ? CGFloat(storedInspector) : defaultInspectorWidth(for: totalWidth), min: inspectorMinWidth, max: inspectorMaxWidth)
            : 0
        let dividers: CGFloat = (showSidebar ? 1 : 0) + (showInspector ? 1 : 0)
        let budget = max(0, totalWidth - contentMinWidth - dividers)
        let overflow = sidebar + inspector - budget
        if overflow > 0 {
            if showInspector {
                inspector -= min(overflow, max(0, inspector - inspectorMinWidth))
            }
            let remaining = sidebar + inspector - budget
            if remaining > 0 && showSidebar {
                sidebar -= min(remaining, max(0, sidebar - sidebarMinWidth))
            }
        }
        return (sidebar, inspector)
    }

    static func clampedSidebarWidth(_ proposed: CGFloat, totalWidth: CGFloat, inspectorWidth: CGFloat) -> CGFloat {
        let reserved = inspectorWidth > 0 ? inspectorWidth + 1 : 0
        let limit = min(sidebarMaxWidth, max(sidebarMinWidth, totalWidth - contentMinWidth - reserved - 1))
        return clamp(proposed, min: sidebarMinWidth, max: limit)
    }

    static func clampedInspectorWidth(_ proposed: CGFloat, totalWidth: CGFloat, sidebarWidth: CGFloat) -> CGFloat {
        let reserved = sidebarWidth > 0 ? sidebarWidth + 1 : 0
        let limit = min(inspectorMaxWidth, max(inspectorMinWidth, totalWidth - contentMinWidth - reserved - 1))
        return clamp(proposed, min: inspectorMinWidth, max: limit)
    }

    static func minimumWidth(showSidebar: Bool, showInspector: Bool) -> CGFloat {
        // Keep the results and search usable when either sidebar is opened.
        max(820, contentMinWidth + (showSidebar ? sidebarMinWidth + 1 : 0) + (showInspector ? inspectorMinWidth + 1 : 0))
    }

    private static func clamp(_ value: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        Swift.min(Swift.max(value, lower), Swift.max(lower, upper))
    }
}

struct SidebarResizeDivider: View {
    let currentWidth: CGFloat
    let direction: CGFloat
    let onResize: (CGFloat) -> Void
    let onReset: () -> Void
    @State private var dragStartWidth: CGFloat?
    @State private var hovered = false
    @State private var cursorActive = false

    private var active: Bool { hovered || dragStartWidth != nil }

    var body: some View {
        Rectangle()
            .fill(active ? AppAppearance.accent.opacity(0.6) : AppAppearance.separator)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .overlay {
                        if active {
                            Rectangle()
                                .fill(AppAppearance.accent.opacity(dragStartWidth != nil ? 0.75 : 0.4))
                                .frame(width: 2)
                                .allowsHitTesting(false)
                        }
                    }
                    .onHover { inside in
                        hovered = inside
                        updateCursor()
                    }
                    .onTapGesture(count: 2, perform: onReset)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let start = dragStartWidth ?? currentWidth
                                if dragStartWidth == nil {
                                    dragStartWidth = start
                                    updateCursor()
                                }
                                onResize(start + direction * value.translation.width)
                            }
                            .onEnded { _ in
                                dragStartWidth = nil
                                updateCursor()
                            }
                    )
            }
            .zIndex(2)
            .onDisappear {
                if cursorActive {
                    NSCursor.pop()
                    cursorActive = false
                }
            }
    }

    private func updateCursor() {
        if active && !cursorActive {
            NSCursor.resizeLeftRight.push()
            cursorActive = true
        } else if !active && cursorActive {
            NSCursor.pop()
            cursorActive = false
        }
    }
}

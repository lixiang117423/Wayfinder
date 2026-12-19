// 窗口外观与通透材质组件（Chrome 简约顶部 + 原生通透玻璃侧边栏 + 浮层原生 Liquid Glass）
// 避免在浅色工具栏上叠加灰蒙蒙玻璃块，仅在侧边栏（behindWindow）与悬浮提示胶囊使用原生通透材质，
// 并自动响应系统「降低透明度」与外观风格切换。

import AppKit
import SwiftUI

/// 原生 macOS 窗口头部与通透外观配置（消除顶部灰条，让窗口栏与 Chrome 风格标签区自然融合）
public struct WindowChromeConfigurator: NSViewRepresentable {
    let isGlassStyle: Bool

    public init(isGlassStyle: Bool) {
        self.isGlassStyle = isGlassStyle
    }

    public func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        applyChrome(for: view)
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        applyChrome(for: nsView)
    }

    private func applyChrome(for view: NSView) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.isOpaque = true
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = isGlassStyle ? .none : .automatic
            window.backgroundColor = isGlassStyle ? .textBackgroundColor : .windowBackgroundColor
        }
    }
}

/// 原生 AppKit behindWindow 通透毛玻璃视图（用于侧边栏与检视面板，柔和透出桌面壁纸而不发灰）
public struct NativeTranslucentSurface: NSViewRepresentable {
    let enabled: Bool
    var material: NSVisualEffectView.Material = .sidebar

    public init(enabled: Bool, material: NSVisualEffectView.Material = .sidebar) {
        self.enabled = enabled
        self.material = material
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        view.material = material
        view.isHidden = !enabled
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.isHidden = !enabled
    }
}

/// 悬浮浮层液态玻璃胶囊修饰器（仅用于 Toast / 拖放提示等真正浮在内容之上的元素）
private struct FloatingGlassCapsuleModifier: ViewModifier {
    let enabled: Bool
    let tint: Color?
    let fallbackFill: Color
    let fallbackStroke: Color
    let fallbackStrokeWidth: CGFloat

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if enabled && !reduceTransparency {
            if #available(macOS 26.0, *) {
                let glass: Glass = tint != nil ? .regular.tint(tint) : .regular
                content.glassEffect(glass, in: Capsule())
            } else {
                content
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 0.8))
            }
        } else {
            content
                .background(Capsule().fill(fallbackFill))
                .overlay(Capsule().stroke(fallbackStroke, lineWidth: fallbackStrokeWidth))
        }
    }
}

/// 滚动边缘柔化过渡修饰器（macOS 26+ 原生 scrollEdgeEffectStyle）
private struct LiquidGlassScrollEdgeModifier: ViewModifier {
    let enabled: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if enabled && !reduceTransparency {
            if #available(macOS 26.0, *) {
                content.scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
            } else {
                content
            }
        } else {
            content
        }
    }
}

/// Chrome 风格圆形悬停图标按钮修饰器
public struct ChromeHoverCircleButtonModifier: ViewModifier {
    let size: CGFloat
    @State private var isHovering = false

    public init(size: CGFloat = 26) {
        self.size = size
    }

    public func body(content: Content) -> some View {
        content
            .frame(width: size, height: size)
            .background(
                Circle()
                    .fill(isHovering ? Color.primary.opacity(0.08) : Color.clear)
            )
            .contentShape(Circle())
            .onHover { hovering in
                isHovering = hovering
            }
    }
}

public extension View {
    func floatingGlassCapsule(
        enabled: Bool,
        tint: Color? = nil,
        fallbackFill: Color = Color(nsColor: .windowBackgroundColor).opacity(0.96),
        fallbackStroke: Color = Color.primary.opacity(0.14),
        fallbackStrokeWidth: CGFloat = 0.8
    ) -> some View {
        modifier(
            FloatingGlassCapsuleModifier(
                enabled: enabled,
                tint: tint,
                fallbackFill: fallbackFill,
                fallbackStroke: fallbackStroke,
                fallbackStrokeWidth: fallbackStrokeWidth
            )
        )
    }

    func liquidGlassScrollEdge(enabled: Bool) -> some View {
        modifier(LiquidGlassScrollEdgeModifier(enabled: enabled))
    }

    func chromeHoverCircle(size: CGFloat = 26) -> some View {
        modifier(ChromeHoverCircleButtonModifier(size: size))
    }
}

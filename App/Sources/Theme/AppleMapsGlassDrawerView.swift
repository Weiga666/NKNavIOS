import SwiftUI
import UIKit

/// Req #117 (v1.0.63): Authentic iOS 26 Apple Maps Interactive Progressive Liquid Glass Drawer.
/// - Floats directly over the live MapLibre canvas (no opaque modal wall, no top-left Close button!).
/// - Supports continuous 1:1 vertical drag resizing & dismissal across **Large (~91%) <-> Medium (~56%) <-> Closed**.
/// - As the user drags downward or dismisses the drawer, the ENTIRE page smoothly transitions through progressive
///   frosted Liquid Glass translucency + subtle content frost dissolve so the live map gently re-emerges through
///   the rounded specular glass sheet (matching Apple Maps iOS 26)!
public struct NKAppleMapsGlassDrawerContainer<Content: View>: View {
    public enum Detent {
        case large
        case medium
    }

    public let theme: ThemeManager
    public let initialDetent: Detent
    public let isDismissingExternally: Bool
    public let onDismissCompleted: () -> Void
    @ViewBuilder public let content: (_ requestDismiss: @escaping () -> Void) -> Content

    @State private var currentDetent: Detent
    @State private var isPresented: Bool = false
    @State private var liveDragTranslation: CGFloat = 0
    @State private var isClosing: Bool = false

    public init(
        theme: ThemeManager,
        initialDetent: Detent = .large,
        isDismissingExternally: Bool = false,
        onDismissCompleted: @escaping () -> Void,
        @ViewBuilder content: @escaping (_ requestDismiss: @escaping () -> Void) -> Content
    ) {
        self.theme = theme
        self.initialDetent = initialDetent
        self.isDismissingExternally = isDismissingExternally
        self.onDismissCompleted = onDismissCompleted
        self.content = content
        self._currentDetent = State(initialValue: initialDetent)
    }

    private func sheetHeight(for detent: Detent, in containerHeight: CGFloat, topSafe: CGFloat) -> CGFloat {
        let usable = max(320, containerHeight - topSafe)
        switch detent {
        case .large:  return max(360, usable - 14)
        case .medium: return max(320, usable * 0.56)
        }
    }

    private func resignKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func performAnimatedDismiss() {
        guard !isClosing else { return }
        resignKeyboard()
        isClosing = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.38, dampingFraction: 0.90)) {
            isPresented = false
            liveDragTranslation = 0
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(340))
            onDismissCompleted()
        }
    }

    public var body: some View {
        GeometryReader { geo in
            let fullH = geo.size.height
            let topSafe = geo.safeAreaInsets.top
            let largeH = sheetHeight(for: .large, in: fullH, topSafe: topSafe)
            let mediumH = sheetHeight(for: .medium, in: fullH, topSafe: topSafe)
            let targetH = (currentDetent == .large) ? largeH : mediumH

            // Vertical offset of the sheet top relative to its fully-open `largeH` baseline
            let restingTopOffset = fullH - targetH
            let closedTopOffset = fullH + 40
            let rawTopOffset: CGFloat = {
                if !isPresented { return closedTopOffset }
                let minTop = max(topSafe + 6, fullH - largeH - 18)
                let dragged = restingTopOffset + liveDragTranslation
                if dragged < minTop {
                    // Gentle rubber-band resistance past full height
                    return minTop - (minTop - dragged) * 0.22
                }
                return dragged
            }()

            // Continuous progress: 1.0 = full height (deep legible glass), 0.55 = mid height (airy map bleed), 0.0 = closed
            let visibleHeight = max(0, fullH - rawTopOffset)
            let openProgress = min(1.0, max(0.0, visibleHeight / max(1.0, largeH)))
            // Smooth curve for progressive glass fade during drag-down & close
            let glassDensity = min(1.0, max(0.0, (openProgress - 0.12) / 0.88))
            // Closing frost blur & fade on inner page content as sheet drops below ~55% height
            let closeFadeProgress = min(1.0, max(0.0, (openProgress - 0.14) / 0.42))
            let closingBlurRadius = (1.0 - closeFadeProgress) * 9.0
            let isDark = theme.effectiveDarkMapMode

            ZStack(alignment: .top) {
                // Subtle progressive backdrop scrim over exposed live map (tapping dismisses smoothly!)
                Color.black
                    .opacity(Double(openProgress) * (isDark ? 0.28 : 0.16))
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        performAnimatedDismiss()
                    }

                // Main Apple Maps Progressive Frosted Liquid Glass Sheet
                VStack(spacing: 0) {
                    // Dedicated interactive drag-handle zone (centered Apple Maps grabber pill)
                    VStack(spacing: 0) {
                        Capsule()
                            .fill(isDark ? Color.white.opacity(0.38) : Color.primary.opacity(0.28))
                            .frame(width: 40, height: 4.5)
                            .padding(.top, 10)
                            .padding(.bottom, 8)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .gesture(drawerDragGesture(largeH: largeH, mediumH: mediumH, fullH: fullH))

                    // Sheet Page Content — smoothly gains frosted glass dissolve + blur while closing!
                    ZStack(alignment: .top) {
                        content {
                            performAnimatedDismiss()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        // Invisible centered drag-down helper over the navigation title (keeps left/right toolbar buttons 100% free!)
                        Color.clear
                            .frame(width: 170, height: 40)
                            .contentShape(Rectangle())
                            .gesture(drawerDragGesture(largeH: largeH, mediumH: mediumH, fullH: fullH))
                    }
                    .blur(radius: closingBlurRadius)
                    .opacity(Double(0.18 + 0.82 * closeFadeProgress))
                }
                .frame(width: geo.size.width, height: max(largeH, visibleHeight + 44), alignment: .top)
                .background {
                    progressiveGlassBackdrop(
                        isDark: isDark,
                        glassDensity: Double(glassDensity),
                        openProgress: Double(openProgress)
                    )
                }
                .clipShape(UnevenRoundedRectangle(
                    topLeadingRadius: 36,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 36,
                    style: .continuous
                ))
                .overlay(alignment: .top) {
                    // Signature iOS 26 Apple Maps bright specular hairline along the rounded top rim
                    UnevenRoundedRectangle(
                        topLeadingRadius: 36,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: 36,
                        style: .continuous
                    )
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? (0.34 * Double(openProgress) + 0.10) : (0.82 * Double(openProgress))),
                                Color.white.opacity(isDark ? 0.08 : 0.22),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .center
                        ),
                        lineWidth: 0.9
                    )
                    .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.28 * Double(openProgress)), radius: 26, x: 0, y: -6)
                .offset(y: rawTopOffset)
            }
            .ignoresSafeArea(edges: .bottom)
            .environment(\.colorScheme, isDark ? .dark : .light)
            .onAppear {
                withAnimation(.spring(response: 0.40, dampingFraction: 0.86)) {
                    isPresented = true
                }
            }
            .onChange(of: isDismissingExternally) { _, shouldDismiss in
                if shouldDismiss {
                    performAnimatedDismiss()
                }
            }
        }
    }

    /// Continuous height-coupled Liquid Glass backdrop:
    /// - Full height (`glassDensity ≈ 1.0`): rich legible dark/light frosted glass matching Apple Maps (`00:04–00:05`)
    /// - Mid height & closing (`glassDensity → 0.0`): progressively transitions into airy translucent frosted glass
    ///   where map colors softly bleed & blur through the entire page (`00:02–00:03`, `00:06–00:07`)!
    @ViewBuilder
    private func progressiveGlassBackdrop(
        isDark: Bool,
        glassDensity: Double,
        openProgress: Double
    ) -> some View {
        let userBias = min(1.0, max(0.0, (theme.glassOpacity - 0.25) / (0.92 - 0.25)))
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 36,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 36,
            style: .continuous
        )
        // Smooth nonlinear ramp: translucent at mid-drag, deep dark frosted near full height, dissolves cleanly to 0 at close
        let materialOpacity = min(1.0, max(0.0, (0.35 + 0.65 * openProgress) * (0.65 + 0.35 * userBias)))
        let darkTintAlpha = (0.14 + 0.74 * pow(glassDensity, 1.35)) * (0.72 + 0.28 * userBias)
        let lightTintAlpha = (0.18 + 0.72 * pow(glassDensity, 1.35)) * (0.72 + 0.28 * userBias)

        ZStack {
            shape
                .fill(isDark ? Material.ultraThinMaterial : Material.regularMaterial)
                .opacity(materialOpacity)

            shape
                .fill(
                    LinearGradient(
                        colors: isDark
                            ? [
                                Color(red: 0.11, green: 0.12, blue: 0.15).opacity(darkTintAlpha * 0.88),
                                Color(red: 0.07, green: 0.08, blue: 0.10).opacity(darkTintAlpha)
                            ]
                            : [
                                Color.white.opacity(lightTintAlpha * 0.90),
                                Color(white: 0.95).opacity(lightTintAlpha)
                            ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        }
    }

    private func drawerDragGesture(largeH: CGFloat, mediumH: CGFloat, fullH: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                if liveDragTranslation == 0 && Swift.abs(value.translation.height) > 8 {
                    resignKeyboard()
                }
                liveDragTranslation = value.translation.height
            }
            .onEnded { value in
                let targetH = (currentDetent == .large) ? largeH : mediumH
                let projectedVisible = targetH - value.predictedEndTranslation.height
                let actualVisible = targetH - value.translation.height
                let velocityDown = value.predictedEndTranslation.height - value.translation.height

                // Fast downward flick or dragged below lower dismissal threshold -> smooth progressive glass close!
                if velocityDown > 220 || projectedVisible < mediumH * 0.64 || actualVisible < mediumH * 0.52 {
                    performAnimatedDismiss()
                    return
                }

                // Snap smoothly between Large and Medium detents (with live map visible above at Medium!)
                let midpoint = (largeH + mediumH) * 0.5
                let nextDetent: Detent = (projectedVisible >= midpoint) ? .large : .medium
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                    currentDetent = nextDetent
                    liveDragTranslation = 0
                }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
    }
}

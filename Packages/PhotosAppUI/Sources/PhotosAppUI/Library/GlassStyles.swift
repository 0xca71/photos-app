import SwiftUI
import UIKit

/// Liquid Glass in SwiftUI (iOS 26), with a material fallback on earlier versions.
extension View {
    @ViewBuilder
    func glassSurface<S: Shape>(_ shape: S, interactive: Bool = true) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
        }
    }
}

/// Groups glass shapes so they blend and morph together (iOS 26).
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// A single gradient behind the Library's status bar, toolbar and subtitle.
struct LibraryTopScrim: View {
    let height: CGFloat

    var body: some View {
        LinearGradient(stops: [
            .init(color: .black.opacity(0.76), location: 0),
            .init(color: .black.opacity(0.58), location: 0.56),
            .init(color: .black.opacity(0), location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .frame(height: height)
        // Expand the container, not just the gradient, to anchor it at the top of the window.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.container, edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Blurred header backdrop used by collection destinations and Random Explore.
struct TopScrim: View {
    var height: CGFloat

    var body: some View {
        ZStack(alignment: .top) {
            // Full blur at the top, easing out downwards.
            VariableBlur()
                .mask(LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.5),
                    .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom))
            // A lighter shade than before (0.42 at the top), so the photos show through a little.
            LinearGradient(stops: [
                .init(color: .black.opacity(0.30), location: 0),
                .init(color: .black.opacity(0.15), location: 0.55),
                .init(color: .black.opacity(0), location: 1),
            ], startPoint: .top, endPoint: .bottom)
        }
        .frame(height: height)
        .allowsHitTesting(false)
    }
}

/// A plain blur (masked by `TopScrim` to fade out).
private struct VariableBlur: UIViewRepresentable {
    func makeUIView(context: Context) -> UIVisualEffectView {
        UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    }

    func updateUIView(_ view: UIVisualEffectView, context: Context) {}
}

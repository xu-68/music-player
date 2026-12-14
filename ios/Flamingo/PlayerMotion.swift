import Observation
import SwiftUI

enum PlayerMotion {
    static func reveal(_ progress: CGFloat) -> CGFloat {
        let t = min(1, max(0, progress / 0.52))
        return t * t * (3 - 2 * t)
    }

    static let control = Animation.spring(response: 0.24, dampingFraction: 0.9)
    static let artwork = Animation.spring(response: 0.42, dampingFraction: 0.92)
    static let panel = Animation.easeOut(duration: 0.24)
    static let reduced = Animation.easeOut(duration: 0.15)
}

enum PlayerPresentationPhase: Equatable { case collapsed, expanding, expanded, dragging, collapsing }

// One coordinator for all tabs. No playback state or audio work lives here.
@Observable final class PlayerPresentation {
    private(set) var phase = PlayerPresentationPhase.collapsed
    private(set) var progress: CGFloat = 0
    @ObservationIgnored var renderedProgress: CGFloat = 0
    @ObservationIgnored private var dragOrigin: CGFloat = 1
    @ObservationIgnored private var generation = UUID()
    var isPresented: Bool { phase != .collapsed }

    func settle(expanded: Bool, reduceMotion: Bool, velocity: CGFloat = 0) {
        if expanded && (phase == .expanded || phase == .expanding) { return }
        if !expanded && (phase == .collapsed || phase == .collapsing) { return }
        let token = UUID()
        generation = token
        let interactive = phase == .dragging
        let returning = interactive && expanded
        let target: CGFloat = expanded ? 1 : 0
        let distance = target - renderedProgress
        let initialVelocity = abs(distance) > 0.001 ? max(-12, min(12, velocity / distance)) : 0
        let spring = Animation.interpolatingSpring(mass: 1, stiffness: returning ? 300 : 260,
                                                   damping: returning ? 34 : 32, initialVelocity: initialVelocity)
        withAnimation(reduceMotion ? PlayerMotion.reduced : spring,
                      completionCriteria: .removed) {
            phase = expanded ? .expanding : .collapsing
            progress = expanded ? 1 : 0
        } completion: { [weak self] in
            guard let self, self.generation == token else { return }
            self.renderedProgress = expanded ? 1 : 0
            self.phase = expanded ? .expanded : .collapsed
        }
    }

    func drag(translation: CGFloat, travel: CGFloat) {
        guard translation.isFinite, travel.isFinite, travel > 0 else { return }
        if phase != .dragging {
            generation = UUID() // Invalidates any interrupted animation completion.
            dragOrigin = min(1, max(0, renderedProgress))
            phase = .dragging
        }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            progress = min(1, max(0, dragOrigin - translation / max(1, travel)))
            renderedProgress = progress
        }
    }

    func endDrag(predictedTranslation: CGFloat, travel: CGFloat, reduceMotion: Bool, velocity: CGFloat = 0) {
        guard phase == .dragging else { return }
        guard predictedTranslation.isFinite, travel.isFinite, travel > 0, velocity.isFinite else {
            settle(expanded: progress > 0.78, reduceMotion: reduceMotion)
            return
        }
        let projected = dragOrigin - predictedTranslation / max(1, travel)
        let threshold: CGFloat = dragOrigin < 0.5 ? 0.22 : 0.78
        settle(expanded: projected > threshold, reduceMotion: reduceMotion, velocity: -velocity / max(1, travel))
    }

    func reset() {
        generation = UUID()
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { progress = 0; renderedProgress = 0; phase = .collapsed }
    }
}

// Keep the controls laid out at full size as the visible panel grows from the dock.
struct PlayerContainerTransform: AnimatableModifier {
    var progress: CGFloat
    var motion: PlayerPresentation
    var expanded: CGRect
    var compact: CGRect
    var reduceMotion: Bool
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue; motion.renderedProgress = newValue }
    }

    func body(content: Content) -> some View {
        let p = min(1, max(0, progress))
        let remaining = reduceMotion ? 0 : 1 - p
        let radius = compact.height * 0.5 * remaining
        let top = expanded.minY + (compact.minY - expanded.minY) * remaining
        let width = expanded.width + (compact.width - expanded.width) * remaining
        let height = expanded.height + (compact.height - expanded.height) * remaining
        let centerX = expanded.midX + (compact.midX - expanded.midX) * remaining

        content
            .opacity(reduceMotion ? Double(p) : Double(PlayerMotion.reveal(p)))
            .position(x: expanded.midX, y: top + expanded.height / 2)
            .mask {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .frame(width: width, height: height)
                    .position(x: centerX, y: top + height / 2)
            }
            .overlay {
                if !reduceMotion && p > 0 && p < 1 {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.42), .clear, .white.opacity(0.16)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                        .frame(width: width, height: height)
                        .position(x: centerX, y: top + height / 2)
                        .opacity(Double(remaining)).allowsHitTesting(false)
                }
            }
    }
}

struct PlayerArtworkTransform: AnimatableModifier {
    var progress: CGFloat
    var visible: Bool
    var compact: CGRect
    var expanded: CGRect

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = min(1, max(0, progress))
        let side = max(1, expanded.width)
        let scale = max(1, compact.width + (side - compact.width) * p) / side
        // The image keeps a constant layout throughout the flight.
        content
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: (7 + 9 * p) / scale, style: .continuous))
            .scaleEffect(scale)
            .opacity(visible ? 1 : 0)
            .animation(nil, value: visible)
            .position(x: compact.midX + (expanded.midX - compact.midX) * p,
                      y: compact.midY + (expanded.midY - compact.midY) * p)
    }
}

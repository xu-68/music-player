import Observation
import SwiftUI
import UIKit

enum PlayerMotion {
    static let control = Animation.spring(response: 0.24, dampingFraction: 0.86)
    static let artworkPlay = Animation.spring(response: 0.48, dampingFraction: 0.76)
    static let artworkPause = Animation.spring(response: 0.36, dampingFraction: 0.92)
    static let panel = Animation.spring(response: 0.38, dampingFraction: 0.88)
    static let reduced = Animation.easeOut(duration: 0.15)
}

enum PlayerPresentationPhase: Equatable {
    case collapsed, expanding, expanded, dragging, collapsing

    var accessibilityDescription: String {
        switch self {
        case .collapsed: return "collapsed"
        case .expanding: return "expanding"
        case .expanded: return "expanded"
        case .dragging: return "dragging"
        case .collapsing: return "collapsing"
        }
    }
}

/// Coordinates expand/collapse between the native TabView+MiniPlayer and the
/// hardware-composited 120Hz UIKit NowPlaying sheet.
@MainActor @Observable final class PlayerPresentation {
    private(set) var phase: PlayerPresentationPhase = .collapsed
    private(set) var isMounted = false
    private(set) var hideArtworkForFlight = false

    @ObservationIgnored var miniPlayerFrameInWindow: CGRect = .zero
    @ObservationIgnored var compactArtworkFrameInWindow: CGRect = .zero
    @ObservationIgnored var expandedArtworkFrameInWindow: CGRect = .zero
    @ObservationIgnored weak var hostController: AnyObject?
    @ObservationIgnored var requestExpandHandler: ((Bool) -> Void)?
    @ObservationIgnored var requestCollapseHandler: ((Bool) -> Void)?
    @ObservationIgnored var requestResetHandler: (() -> Void)?

    var isPresented: Bool { phase != .collapsed }

    func expand(reduceMotion: Bool) {
        isMounted = true
        requestExpandHandler?(reduceMotion)
    }

    func collapse(reduceMotion: Bool) {
        requestCollapseHandler?(reduceMotion)
    }

    func reset() {
        requestResetHandler?()
        phase = .collapsed
        hideArtworkForFlight = false
    }

    func updatePhase(_ newPhase: PlayerPresentationPhase, flyingArtwork: Bool) {
        if phase != newPhase { phase = newPhase }
        if hideArtworkForFlight != flyingArtwork { hideArtworkForFlight = flyingArtwork }
        if newPhase != .collapsed && !isMounted {
            isMounted = true
        }
    }
}

/// Native UIKit 120Hz interactive sheet transition container that mirrors iOS 18 Apple Music:
/// - Background TabView scales smoothly to 0.92 with continuous 12pt top corners & ambient dimming
/// - Player container morphs purely via CALayer frame + cornerRadius (ZERO SwiftUI .mask offscreen pass)
/// - Dedicated UIImageView flies the artwork with real CALayer shadowPath from MiniPlayer to full cover
/// - Native UIPanGestureRecognizer supports both upward drag on MiniPlayer and downward drag on NowPlaying
struct PlayerSheetHost<Content: View, PlayerContent: View>: UIViewControllerRepresentable {
    var presentation: PlayerPresentation
    var hasCurrentTrack: Bool
    var currentArtworkFilename: String?
    var reduceMotion: Bool
    @ViewBuilder var content: () -> Content
    @ViewBuilder var playerContent: () -> PlayerContent

    func makeUIViewController(context: Context) -> PlayerSheetHostController<Content, PlayerContent> {
        let controller = PlayerSheetHostController(
            presentation: presentation,
            content: content(),
            playerContent: playerContent()
        )
        controller.hasCurrentTrack = hasCurrentTrack
        controller.currentArtworkFilename = currentArtworkFilename
        controller.reduceMotion = reduceMotion
        return controller
    }

    func updateUIViewController(_ controller: PlayerSheetHostController<Content, PlayerContent>, context: Context) {
        controller.hasCurrentTrack = hasCurrentTrack
        controller.currentArtworkFilename = currentArtworkFilename
        controller.reduceMotion = reduceMotion
        controller.updateViews(content: content(), playerContent: playerContent())
    }
}

final class PlayerSheetHostController<Content: View, PlayerContent: View>: UIViewController, UIGestureRecognizerDelegate {
    private let presentation: PlayerPresentation
    private let contentHost: UIHostingController<Content>
    private var playerHost: UIHostingController<PlayerContent>?
    private var latestPlayerContent: PlayerContent

    private let dimmingView = UIView()
    private let playerContainer = UIView()
    private let playerBackdrop = UIView()
    private let flyingShadowContainer = UIView()
    private let flyingImageView = UIImageView()

    var hasCurrentTrack = false {
        didSet {
            if !hasCurrentTrack && presentation.isPresented {
                resetImmediately()
            }
        }
    }
    var currentArtworkFilename: String?
    var reduceMotion = false

    private var currentProgress: CGFloat = 0
    private var dragStartProgress: CGFloat = 0
    private var activeAnimator: UIViewPropertyAnimator?
    private var animationGeneration = UUID()
    private var isDragging = false

    private lazy var expandPan = UIPanGestureRecognizer(target: self, action: #selector(handleExpandPan(_:)))
    private lazy var dismissPan = UIPanGestureRecognizer(target: self, action: #selector(handleDismissPan(_:)))

    override var preferredStatusBarStyle: UIStatusBarStyle {
        currentProgress > 0.45 ? .lightContent : .default
    }

    override var childForStatusBarStyle: UIViewController? {
        currentProgress > 0.45 ? nil : contentHost
    }

    init(presentation: PlayerPresentation, content: Content, playerContent: PlayerContent) {
        self.presentation = presentation
        self.contentHost = UIHostingController(rootView: content)
        self.latestPlayerContent = playerContent
        super.init(nibName: nil, bundle: nil)

        presentation.hostController = self
        presentation.requestExpandHandler = { [weak self] reduced in
            self?.animate(toExpanded: true, reduceMotion: reduced, initialVelocity: 0)
        }
        presentation.requestCollapseHandler = { [weak self] reduced in
            self?.animate(toExpanded: false, reduceMotion: reduced, initialVelocity: 0)
        }
        presentation.requestResetHandler = { [weak self] in
            self?.resetImmediately()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        addChild(contentHost)
        contentHost.view.frame = view.bounds
        contentHost.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentHost.view.layer.cornerCurve = .continuous
        view.addSubview(contentHost.view)
        contentHost.didMove(toParent: self)

        dimmingView.backgroundColor = .black
        dimmingView.alpha = 0
        dimmingView.isUserInteractionEnabled = false
        dimmingView.frame = view.bounds
        dimmingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(dimmingView)

        playerContainer.isHidden = true
        playerContainer.clipsToBounds = true
        playerContainer.layer.cornerCurve = .continuous
        playerContainer.backgroundColor = .clear
        view.addSubview(playerContainer)

        playerBackdrop.backgroundColor = UIColor(red: 0.11, green: 0.11, blue: 0.13, alpha: 1)
        playerBackdrop.frame = view.bounds
        playerBackdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        playerContainer.addSubview(playerBackdrop)

        flyingShadowContainer.isHidden = true
        flyingShadowContainer.isUserInteractionEnabled = false
        flyingShadowContainer.layer.shadowColor = UIColor.black.cgColor
        flyingShadowContainer.layer.shadowOffset = CGSize(width: 0, height: 14)
        flyingShadowContainer.layer.shadowRadius = 22
        flyingShadowContainer.layer.shadowOpacity = 0.36

        flyingImageView.contentMode = .scaleAspectFill
        flyingImageView.clipsToBounds = true
        flyingImageView.layer.cornerCurve = .continuous
        flyingImageView.backgroundColor = .secondarySystemBackground
        flyingShadowContainer.addSubview(flyingImageView)
        view.addSubview(flyingShadowContainer)

        expandPan.delegate = self
        expandPan.maximumNumberOfTouches = 1
        contentHost.view.addGestureRecognizer(expandPan)

        dismissPan.delegate = self
        dismissPan.maximumNumberOfTouches = 1
        playerContainer.addGestureRecognizer(dismissPan)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if activeAnimator == nil && !isDragging {
            if currentProgress >= 0.999 {
                applyProgress(1, settled: true)
            } else if currentProgress <= 0.001 {
                applyProgress(0, settled: true)
            }
        }
        if let playerHost {
            playerHost.view.frame = view.bounds
        }
    }

    func updateViews(content: Content, playerContent: PlayerContent) {
        contentHost.rootView = content
        latestPlayerContent = playerContent
        if let playerHost {
            playerHost.rootView = playerContent
        }
    }

    private func ensurePlayerMounted() {
        guard playerHost == nil else { return }
        let host = UIHostingController(rootView: latestPlayerContent)
        host.view.backgroundColor = .clear
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addChild(host)
        playerContainer.addSubview(host.view)
        host.didMove(toParent: self)
        playerHost = host
        playerContainer.layoutIfNeeded()
    }

    private func defaultMiniPlayerRect() -> CGRect {
        let recorded = presentation.miniPlayerFrameInWindow
        if recorded.width > 40 && recorded.height > 20 {
            return view.convert(recorded, from: nil)
        }
        let bottomInset = view.safeAreaInsets.bottom
        return CGRect(x: 12, y: view.bounds.height - bottomInset - 49 - 64, width: max(100, view.bounds.width - 24), height: 56)
    }

    private func compactArtworkRect() -> CGRect {
        let recorded = presentation.compactArtworkFrameInWindow
        if recorded.width > 10 && recorded.height > 10 {
            return view.convert(recorded, from: nil)
        }
        let mini = defaultMiniPlayerRect()
        return CGRect(x: mini.minX + 10, y: mini.minY + 8, width: 40, height: 40)
    }

    private func expandedArtworkRect() -> CGRect {
        let recorded = presentation.expandedArtworkFrameInWindow
        if recorded.width > 40 && recorded.height > 40 {
            return view.convert(recorded, from: nil)
        }
        let side = min(view.bounds.width - 56, view.bounds.height * 0.42)
        let x = (view.bounds.width - side) / 2
        let y = view.safeAreaInsets.top + 48
        return CGRect(x: x, y: y, width: side, height: side)
    }

    private func screenCornerRadius() -> CGFloat {
        view.safeAreaInsets.bottom > 0 ? 44 : 18
    }

    private func prepareFlyingArtworkIfNeeded() -> Bool {
        guard !reduceMotion,
              let filename = currentArtworkFilename,
              let img = ArtworkCache.shared.cachedImage(filename, tier: .full)
                ?? ArtworkCache.shared.cachedImage(filename, tier: .card)
                ?? ArtworkCache.shared.cachedImage(filename, tier: .thumbnail) else {
            return false
        }
        flyingImageView.image = img
        flyingShadowContainer.isHidden = false
        return true
    }

    private func applyProgress(_ raw: CGFloat, settled: Bool, showFlyingArtwork: Bool = false) {
        let p = min(1, max(0, raw))
        currentProgress = p

        // 1. Background card depth (classic iOS 18 Apple Music sheet scale & corner radius)
        let bgScale: CGFloat = reduceMotion ? 1.0 : (1.0 - 0.08 * p)
        let bgYOffset: CGFloat = reduceMotion ? 0 : (view.safeAreaInsets.top * 0.22 * p)
        contentHost.view.transform = CGAffineTransform(translationX: 0, y: bgYOffset).scaledBy(x: bgScale, y: bgScale)
        contentHost.view.layer.cornerRadius = reduceMotion ? 0 : (14 * p)
        contentHost.view.clipsToBounds = !reduceMotion && p > 0.001
        dimmingView.alpha = 0.28 * p

        // 2. Player container morph via pure CALayer frame + cornerRadius (no offscreen .mask!)
        let miniRect = defaultMiniPlayerRect()
        let fullRect = view.bounds

        if reduceMotion {
            playerContainer.frame = fullRect
            playerContainer.layer.cornerRadius = 0
            playerContainer.alpha = p
            playerHost?.view.alpha = 1
        } else {
            let x = miniRect.minX + (fullRect.minX - miniRect.minX) * p
            let y = miniRect.minY + (fullRect.minY - miniRect.minY) * p
            let w = miniRect.width + (fullRect.width - miniRect.width) * p
            let h = miniRect.height + (fullRect.height - miniRect.height) * p
            playerContainer.frame = CGRect(x: x, y: y, width: max(1, w), height: max(1, h))
            let targetRadius: CGFloat = settled && p >= 0.999 ? 0 : (14 + (screenCornerRadius() - 14) * p)
            playerContainer.layer.cornerRadius = targetRadius
            playerContainer.alpha = min(1, p / 0.14)
            playerHost?.view.alpha = min(1, max(0, (p - 0.05) / 0.30))
        }

        // 3. Flying artwork layer interpolation
        if showFlyingArtwork && !reduceMotion {
            let fromRect = compactArtworkRect()
            let toRect = expandedArtworkRect()
            let fx = fromRect.minX + (toRect.minX - fromRect.minX) * p
            let fy = fromRect.minY + (toRect.minY - fromRect.minY) * p
            let fw = fromRect.width + (toRect.width - fromRect.width) * p
            let fh = fromRect.height + (toRect.height - fromRect.height) * p
            let frame = CGRect(x: fx, y: fy, width: max(1, fw), height: max(1, fh))
            let radius = 7 + (12 - 7) * p
            flyingShadowContainer.frame = frame
            flyingImageView.frame = flyingShadowContainer.bounds
            flyingImageView.layer.cornerRadius = radius
            flyingShadowContainer.layer.shadowPath = UIBezierPath(roundedRect: flyingShadowContainer.bounds, cornerRadius: radius).cgPath
            flyingShadowContainer.layer.shadowOpacity = Float(0.10 + 0.30 * p)
            flyingShadowContainer.layer.shadowRadius = 4 + 22 * p
            flyingShadowContainer.layer.shadowOffset = CGSize(width: 0, height: 2 + 14 * p)
        }

        playerContainer.isHidden = settled && p <= 0.001
        contentHost.view.isUserInteractionEnabled = p < 0.5
    }

    private func animate(toExpanded: Bool, reduceMotion: Bool, initialVelocity: CGFloat) {
        guard hasCurrentTrack || !toExpanded else { return }
        if toExpanded {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            ensurePlayerMounted()
            playerContainer.isHidden = false
        }

        if let running = activeAnimator {
            running.stopAnimation(true)
            activeAnimator = nil
        }

        let token = UUID()
        animationGeneration = token

        // If starting from collapsed, snap container to MiniPlayer origin before animating.
        if toExpanded && currentProgress <= 0.001 {
            applyProgress(0, settled: false, showFlyingArtwork: false)
        }

        let canFly = prepareFlyingArtworkIfNeeded()
        if canFly {
            applyProgress(currentProgress, settled: false, showFlyingArtwork: true)
        }
        presentation.updatePhase(toExpanded ? .expanding : .collapsing, flyingArtwork: canFly)

        let targetProgress: CGFloat = toExpanded ? 1 : 0
        let animator: UIViewPropertyAnimator
        if reduceMotion {
            animator = UIViewPropertyAnimator(duration: 0.16, curve: .easeOut)
        } else {
            let distance = max(0.05, abs(targetProgress - currentProgress))
            let clampedVel = max(-10, min(10, initialVelocity / distance))
            let timing = UISpringTimingParameters(
                dampingRatio: toExpanded ? 0.86 : 0.90,
                initialVelocity: CGVector(dx: 0, dy: clampedVel)
            )
            animator = UIViewPropertyAnimator(duration: toExpanded ? 0.48 : 0.42, timingParameters: timing)
        }

        animator.addAnimations { [weak self] in
            guard let self else { return }
            self.applyProgress(targetProgress, settled: true, showFlyingArtwork: canFly)
            self.setNeedsStatusBarAppearanceUpdate()
        }

        animator.addCompletion { [weak self] position in
            guard let self, self.animationGeneration == token else { return }
            self.activeAnimator = nil
            let finishedExpanded = (position == .end) ? toExpanded : !toExpanded
            self.flyingShadowContainer.isHidden = true
            self.applyProgress(finishedExpanded ? 1 : 0, settled: true, showFlyingArtwork: false)
            self.presentation.updatePhase(finishedExpanded ? .expanded : .collapsed, flyingArtwork: false)
            self.setNeedsStatusBarAppearanceUpdate()
        }

        activeAnimator = animator
        animator.startAnimation()
    }

    private func resetImmediately() {
        animationGeneration = UUID()
        activeAnimator?.stopAnimation(true)
        activeAnimator = nil
        isDragging = false
        flyingShadowContainer.isHidden = true
        applyProgress(0, settled: true, showFlyingArtwork: false)
        presentation.updatePhase(.collapsed, flyingArtwork: false)
        setNeedsStatusBarAppearanceUpdate()
    }

    // MARK: - 120Hz Interactive Gestures

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: view)
        // Require clearly vertical pan so horizontal swipes (MiniPlayer skip / scrubbers) stay crisp.
        guard abs(velocity.y) > abs(velocity.x) * 1.25 else { return false }

        if pan === expandPan {
            guard hasCurrentTrack, presentation.phase == .collapsed else { return false }
            let location = pan.location(in: view)
            let miniRect = defaultMiniPlayerRect().insetBy(dx: -8, dy: -8)
            return miniRect.contains(location) && velocity.y < 0
        }

        if pan === dismissPan {
            guard presentation.phase == .expanded || presentation.phase == .expanding else { return false }
            guard velocity.y > 0 else { return false }
            // Never steal touches from interactive sliders (UIControl / MPVolumeView).
            let locInContainer = pan.location(in: playerContainer)
            if let hit = playerContainer.hitTest(locInContainer, with: nil) {
                var cursor: UIView? = hit
                while let v = cursor {
                    if v is AdaptiveScrubberControl || v is AdaptiveVolumeContainer || v is UISlider {
                        return false
                    }
                    if let scroll = v as? UIScrollView, scroll.contentOffset.y > -scroll.adjustedContentInset.top + 4 {
                        return false
                    }
                    cursor = v.superview
                }
            }
            return true
        }
        return true
    }

    @objc private func handleExpandPan(_ pan: UIPanGestureRecognizer) {
        let travel = max(120, defaultMiniPlayerRect().minY)
        switch pan.state {
        case .began:
            ensurePlayerMounted()
            playerContainer.isHidden = false
            activeAnimator?.stopAnimation(true)
            activeAnimator = nil
            animationGeneration = UUID()
            isDragging = true
            dragStartProgress = currentProgress
            let canFly = prepareFlyingArtworkIfNeeded()
            presentation.updatePhase(.dragging, flyingArtwork: canFly)
        case .changed:
            let dy = pan.translation(in: view).y
            let next = min(1, max(0, dragStartProgress - dy / travel))
            applyProgress(next, settled: false, showFlyingArtwork: !flyingShadowContainer.isHidden)
        case .ended, .cancelled:
            isDragging = false
            let vy = pan.velocity(in: view).y
            let projected = currentProgress - (vy * 0.16) / travel
            let shouldExpand = projected > 0.25 || vy < -500
            animate(toExpanded: shouldExpand, reduceMotion: reduceMotion, initialVelocity: -vy / travel)
        default:
            break
        }
    }

    @objc private func handleDismissPan(_ pan: UIPanGestureRecognizer) {
        let travel = max(180, defaultMiniPlayerRect().minY)
        switch pan.state {
        case .began:
            activeAnimator?.stopAnimation(true)
            activeAnimator = nil
            animationGeneration = UUID()
            isDragging = true
            dragStartProgress = currentProgress
            let canFly = prepareFlyingArtworkIfNeeded()
            presentation.updatePhase(.dragging, flyingArtwork: canFly)
        case .changed:
            let dy = pan.translation(in: view).y
            let next = min(1, max(0, dragStartProgress - dy / travel))
            applyProgress(next, settled: false, showFlyingArtwork: !flyingShadowContainer.isHidden)
        case .ended, .cancelled:
            isDragging = false
            let vy = pan.velocity(in: view).y
            let projected = currentProgress - (vy * 0.18) / travel
            let shouldStayExpanded = projected > 0.72 && vy < 700
            animate(toExpanded: shouldStayExpanded, reduceMotion: reduceMotion, initialVelocity: -vy / travel)
        default:
            break
        }
    }
}

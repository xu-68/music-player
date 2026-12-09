import Observation
import QuartzCore

/// High-refresh-rate CADisplayLink clock tuned for ProMotion 120Hz.
/// Only runs when actively needed (e.g., visible karaoke lyrics while playing).
@MainActor @Observable final class ProMotionPlaybackClock {
    private(set) var time: Double = 0

    @ObservationIgnored private var displayLink: CADisplayLink?
    @ObservationIgnored private var source: (() -> Double)?
    @ObservationIgnored private var running = false

    func configure(active: Bool, reducedMotion: Bool, source: @escaping () -> Double) {
        self.source = source
        let current = source()
        if abs(current - time) > 0.0005 {
            time = current
        }

        if active {
            if !running {
                start(reducedMotion: reducedMotion)
            } else if let displayLink {
                applyFrameRate(to: displayLink, reducedMotion: reducedMotion)
            }
        } else if running {
            stop()
        }
    }

    func syncNow(_ value: Double) {
        time = value
    }

    private func start(reducedMotion: Bool) {
        stop()
        let link = CADisplayLink(target: self, selector: #selector(step))
        applyFrameRate(to: link, reducedMotion: reducedMotion)
        link.add(to: .main, forMode: .common)
        displayLink = link
        running = true
    }

    private func applyFrameRate(to link: CADisplayLink, reducedMotion: Bool) {
        if reducedMotion {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 20)
        } else {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        running = false
    }

    @objc private func step() {
        guard let source else { return }
        let next = source()
        if abs(next - time) > 0.0005 {
            time = next
        }
    }

    deinit {
        displayLink?.invalidate()
    }
}

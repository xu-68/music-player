import FlamingoCore
import MetalKit
import QuartzCore
import simd
import SwiftUI

struct FlowingArtworkBackground: View {
    var track: Track?
    var active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var palette: ArtworkColorPalette = .fallback

    private var shouldAnimate: Bool {
        active && !reduceMotion && scenePhase == .active
    }

    var body: some View {
        Group {
            if MTLCreateSystemDefaultDevice() != nil {
                ArtworkMeshMetalView(palette: palette, active: shouldAnimate)
            } else {
                LinearGradient(
                    colors: [
                        palette.swiftUIColors[0],
                        palette.swiftUIColors[2],
                        palette.swiftUIColors[1]
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: track?.artworkFilename) {
            let filename = track?.artworkFilename
            if let cached = ArtworkCache.shared.cachedPalette(filename) {
                palette = cached
            } else {
                palette = await ArtworkCache.shared.loadPalette(filename)
            }
        }
    }
}

private struct MeshUniforms {
    var time: Float
    var aspect: Float
    var padding: SIMD2<Float>
    var color0: SIMD4<Float>
    var color1: SIMD4<Float>
    var color2: SIMD4<Float>
    var color3: SIMD4<Float>
}

private struct ArtworkMeshMetalView: UIViewRepresentable {
    var palette: ArtworkColorPalette
    var active: Bool

    func makeCoordinator() -> Renderer { Renderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MTLCreateSystemDefaultDevice()
        view.framebufferOnly = true
        view.clearColor = MTLClearColor(red: 0.08, green: 0.08, blue: 0.1, alpha: 1)
        view.colorPixelFormat = .bgra8Unorm
        view.isOpaque = true
        view.isUserInteractionEnabled = false
        // Render dreamy fluid mesh at 0.5x scale and let GPU bilinear upscale cleanly.
        // Uses 1/36th the pixels of the old 11.9M-px blur(120) with <0.25ms GPU time.
        view.contentScaleFactor = 0.5
        view.preferredFramesPerSecond = 60
        view.enableSetNeedsDisplay = false
        view.isPaused = !active
        context.coordinator.configure(view: view, palette: palette)
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.update(view: view, palette: palette, active: active)
    }

    static func dismantleUIView(_ view: MTKView, coordinator: Renderer) {
        view.isPaused = true
        view.delegate = nil
    }

    @MainActor final class Renderer: NSObject, MTKViewDelegate {
        private var commandQueue: MTLCommandQueue?
        private var pipeline: MTLRenderPipelineState?
        private var currentColors: [SIMD3<Float>] = ArtworkColorPalette.fallback.colors
        private var targetColors: [SIMD3<Float>] = ArtworkColorPalette.fallback.colors
        private var isTransitioningPalette = false
        private var elapsed: Float = 0
        private var lastFrameTimestamp: CFTimeInterval = 0
        private var wantsContinuousAnimation = false
        private var needsInitialDraw = true

        func configure(view: MTKView, palette: ArtworkColorPalette) {
            currentColors = palette.colors
            targetColors = palette.colors
            guard let device = view.device else { return }
            commandQueue = device.makeCommandQueue()
            guard let library = device.makeDefaultLibrary(),
                  let vFunc = library.makeFunction(name: "artworkMeshVertex"),
                  let fFunc = library.makeFunction(name: "artworkMeshFragment") else {
                return
            }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vFunc
            desc.fragmentFunction = fFunc
            desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
            pipeline = try? device.makeRenderPipelineState(descriptor: desc)
        }

        func update(view: MTKView, palette: ArtworkColorPalette, active: Bool) {
            wantsContinuousAnimation = active
            if palette.colors != targetColors {
                targetColors = palette.colors
                isTransitioningPalette = true
                lastFrameTimestamp = CACurrentMediaTime()
            }
            let shouldRun = wantsContinuousAnimation || isTransitioningPalette
            if shouldRun {
                if view.isPaused {
                    lastFrameTimestamp = CACurrentMediaTime()
                    view.isPaused = false
                }
            } else if needsInitialDraw {
                view.isPaused = true
                view.draw()
            } else {
                view.isPaused = true
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            if view.isPaused {
                view.draw()
            }
        }

        func draw(in view: MTKView) {
            guard let pipeline,
                  let commandQueue,
                  let descriptor = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let cmdBuffer = commandQueue.makeCommandBuffer(),
                  let encoder = cmdBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
                return
            }

            let now = CACurrentMediaTime()
            let dt = lastFrameTimestamp > 0 ? Float(min(0.05, max(0, now - lastFrameTimestamp))) : 0.016
            lastFrameTimestamp = now

            if wantsContinuousAnimation {
                elapsed += dt
            }

            if isTransitioningPalette {
                let factor = min(1.0, dt * 4.5)
                var maxDiff: Float = 0
                for i in 0..<min(currentColors.count, targetColors.count) {
                    currentColors[i] = simd_mix(currentColors[i], targetColors[i], SIMD3<Float>(repeating: factor))
                    let d = simd_distance(currentColors[i], targetColors[i])
                    if d > maxDiff { maxDiff = d }
                }
                if maxDiff < 0.002 {
                    currentColors = targetColors
                    isTransitioningPalette = false
                    if !wantsContinuousAnimation {
                        view.isPaused = true
                    }
                }
            }

            needsInitialDraw = false
            let drawableSize = view.drawableSize
            let aspect = drawableSize.height > 0 ? Float(drawableSize.width / drawableSize.height) : 0.46

            var uniforms = MeshUniforms(
                time: elapsed,
                aspect: aspect,
                padding: .zero,
                color0: SIMD4<Float>(currentColors[0], 1),
                color1: SIMD4<Float>(currentColors[1], 1),
                color2: SIMD4<Float>(currentColors[2], 1),
                color3: SIMD4<Float>(currentColors[3], 1)
            )

            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MeshUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()

            cmdBuffer.present(drawable)
            cmdBuffer.commit()
        }
    }
}

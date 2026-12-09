//
//  TieDyeBackdrop.swift
//  Sonex
//
//  VIS-26 (owner, Dec 2): the app background is a grainy, swirling modern
//  tie-dye: mostly black, with vibrant red and green swirls and film grain,
//  drifting slowly. Replaces the blurred blobs of VIS-15.
//
//  How: one small fragment shader (warped sine fields, a few dozen operations
//  per pixel) drawn by MTKView. The grain shakes the color thresholds, so it
//  is strongest where colors blend, like the reference. The shader is compiled
//  from source at first use, so the build needs no Metal toolchain.
//
//  Battery / memory: 20 frames a second, only on the selected tab, while the
//  app is active and Reduce Motion is off; 1.5x resolution and two buffers.
//  Sheets and pushed screens (`SonexBackdrop`) show a still, dimmed frame.
//
//  Contrast: the shader caps luminance at 0.13, so solid Milk text stays at
//  about 4.5:1 or better even over the brightest swirl.
//

import MetalKit
import SwiftUI
import SonexShared

struct TieDyeBackdrop: View {
    /// False draws a single still frame (sub-screens, unselected tabs).
    var animated = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TieDyeMetalView(isRunning: animated && !reduceMotion && scenePhase == .active)
            .background(Color.black)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The moving backdrop for a tab root: animates only while that tab is selected.
struct TabBackdrop: View {
    let tab: SonexTab
    @Environment(TabRouter.self) private var router

    var body: some View {
        TieDyeBackdrop(animated: router.selectedTab == tab)
    }
}

private struct TieDyeMetalView: UIViewRepresentable {
    let isRunning: Bool

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: TieDyeRenderer.shared?.device)
        view.delegate = TieDyeRenderer.shared
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.backgroundColor = .black
        view.isOpaque = true
        view.contentScaleFactor = 1.5
        view.preferredFramesPerSecond = 20
        (view.layer as? CAMetalLayer)?.maximumDrawableCount = 2
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        // Paused views redraw once when shown or resized (setNeedsDisplay).
        view.enableSetNeedsDisplay = !isRunning
        view.isPaused = !isRunning
        if !isRunning { view.setNeedsDisplay() }
    }
}

/// One renderer for every backdrop: they share the pipeline and the clock, so
/// switching tabs or opening a sheet continues the same pattern.
private final class TieDyeRenderer: NSObject, MTKViewDelegate {
    /// Nil when Metal isn't available: the backdrop is then plain black.
    static let shared = make()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    /// Seconds of drift so far. Advances only while a backdrop is animating.
    private var clock: Float = 40
    private var lastDraw: CFTimeInterval = 0

    private init(device: MTLDevice, queue: MTLCommandQueue, pipeline: MTLRenderPipelineState) {
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        super.init()
    }

    private static func make() -> TieDyeRenderer? {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "tieDyeVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "tieDyeFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
            return TieDyeRenderer(device: device, queue: queue, pipeline: pipeline)
        } catch {
            print("⚠️ [TieDyeBackdrop] Shader unavailable, plain black instead: \(error)")
            return nil
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        if view.isPaused { view.setNeedsDisplay() }
    }

    func draw(in view: MTKView) {
        if !view.isPaused {
            let now = CACurrentMediaTime()
            clock += Float(min(max(now - lastDraw, 0), 0.1)) // no jump after a pause
            lastDraw = now
        }
        guard view.drawableSize.width > 0, let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable, let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var uniforms = SIMD4<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height), clock, 0)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    vertex float4 tieDyeVertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);       // one full-screen triangle
        return float4(p * 2.0 - 1.0, 0.0, 1.0);
    }

    static float hash(float2 p) {
        float3 q = fract(float3(p.xyx) * 0.1031);
        q += dot(q, q.yzx + 33.33);
        return fract((q.x + q.y) * q.z);
    }

    fragment float4 tieDyeFragment(float4 pos [[position]], constant float4 &u [[buffer(0)]]) {
        float2 p = (pos.xy - 0.5 * u.xy) / u.x * 2.2;
        float t = u.z * 0.06;

        // Fold the plane over itself: long, liquid swirls.
        for (int i = 1; i < 5; i++) {
            float n = float(i);
            p.x += 0.62 / n * sin(n * 1.25 * p.y + t + n * 1.7);
            p.y += 0.62 / n * cos(n * 1.15 * p.x - t * 0.8 + n * 2.3);
        }

        // Grain moves the thresholds, so blends break up into film grain.
        float grain = hash(pos.xy) - 0.5;
        // The powers keep most of the screen black.
        float a = pow(0.5 + 0.5 * sin(p.x * 1.7 + p.y * 0.8 + t * 0.5), 2.6) + grain * 0.16;
        float b = pow(0.5 + 0.5 * sin(p.y * 1.6 - p.x * 0.7 - t * 0.4 + 2.0), 3.2) + grain * 0.16;

        float green = smoothstep(0.60, 0.84, a) * (1.0 - smoothstep(0.86, 0.97, a))   // rim around red
                    + 0.75 * smoothstep(0.84, 1.02, b) * (1.0 - smoothstep(0.62, 0.84, a));
        float red   = smoothstep(0.84, 0.95, a);
        float core  = smoothstep(0.97, 1.06, a);

        float3 c = green * float3(0.05, 0.50, 0.17)
                 + red   * mix(float3(0.86, 0.07, 0.09), float3(0.55, 0.02, 0.16), core);
        c += grain * 0.035;
        c = max(c, 0.0);

        // Keep text readable: cap the (linear) luminance.
        float3 lin = pow(c, 2.2);
        float lum = dot(lin, float3(0.2126, 0.7152, 0.0722));
        if (lum > 0.13) { c = pow(lin * (0.13 / lum), 1.0 / 2.2); }
        return float4(c, 1.0);
    }
    """
}

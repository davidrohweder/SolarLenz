import Metal
import MetalPerformanceShaders
import RealityKit

/// Lets bright things glow: keeps the brightest pixels, blurs them and adds them back.
@MainActor
final class Bloom {
    private var down: MPSImageBilinearScale?
    private var keep: MPSImageThresholdToZero?
    private var blur: MPSImageGaussianBlur?
    private var wide: MPSImageGaussianBlur?
    private var mix: MTLComputePipelineState?
    private var small: MTLTexture?, bright: MTLTexture?, soft: MTLTexture?, softer: MTLTexture?

    /// Compiled on the phone, so that building the app needs no extra Metal download.
    /// The screen's texture may be sRGB, which a compute step can't write to directly, so `encode` does that step by hand.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    kernel void addGlow(texture2d<float, access::read> scene [[texture(0)]], texture2d<float, access::sample> soft [[texture(1)]],
                        texture2d<float, access::sample> wide [[texture(2)]], texture2d<float, access::write> out [[texture(3)]],
                        constant bool &encode [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
        if (at.x >= out.get_width() || at.y >= out.get_height()) { return; }
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float2 uv = (float2(at) + 0.5) / float2(out.get_width(), out.get_height());
        float4 c = scene.read(at);
        float3 v = max(c.rgb + soft.sample(s, uv).rgb * 0.55 + wide.sample(s, uv).rgb * 0.5, 0.0);
        if (encode) { v = select(1.055 * pow(v, 1.0 / 2.4) - 0.055, v * 12.92, v <= 0.0031308); }
        out.write(float4(v, c.a), at);
    }
    """

    static func attach(to view: ARView) {
        guard let device = MTLCreateSystemDefaultDevice(), MPSSupportsMTLDevice(device) else { return }
        let bloom = Bloom()
        guard bloom.prepare(device) else { return }
        view.renderCallbacks.postProcess = { context in bloom.draw(context) }
    }

    private func prepare(_ device: MTLDevice) -> Bool {
        do {
            guard let function = try device.makeLibrary(source: Self.source, options: nil).makeFunction(name: "addGlow") else { return false }
            mix = try device.makeComputePipelineState(function: function)
        } catch {
            // Without the glow the picture is still right.
            Log.scene.error("Glow: \(String(describing: error))")
            return false
        }
        down = MPSImageBilinearScale(device: device)
        keep = MPSImageThresholdToZero(device: device, thresholdValue: 0.78, linearGrayColorTransform: nil)
        blur = MPSImageGaussianBlur(device: device, sigma: 5)
        wide = MPSImageGaussianBlur(device: device, sigma: 18)
        return true
    }

    private func texture(_ context: ARView.PostProcessContext) -> MTLTexture? {
        let source = context.sourceColorTexture
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: max(1, source.width / 4), height: max(1, source.height / 4), mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        return context.device.makeTexture(descriptor: d)
    }

    /// The same texture without its sRGB step, or nil when it has none.
    private static func plain(_ t: MTLTexture) -> MTLTexture? {
        let format: MTLPixelFormat? = switch t.pixelFormat {
        case .bgra8Unorm_srgb: .bgra8Unorm
        case .rgba8Unorm_srgb: .rgba8Unorm
        case .bgr10_xr_srgb: .bgr10_xr
        case .bgra10_xr_srgb: .bgra10_xr
        default: nil
        }
        return format.flatMap(t.makeTextureView(pixelFormat:))
    }

    private var hasLogged = false
    private func draw(_ context: ARView.PostProcessContext) {
        let source = context.sourceColorTexture, buffer = context.commandBuffer
        if !hasLogged { hasLogged = true; Log.scene.notice("Glow from \(source.pixelFormat.rawValue) to \(context.targetColorTexture.pixelFormat.rawValue)") }
        if small?.width != max(1, source.width / 4) || small?.height != max(1, source.height / 4) {
            (small, bright, soft, softer) = (texture(context), texture(context), texture(context), texture(context))
        }
        guard let small, let bright, let soft, let softer, let down, let keep, let blur, let wide, let mix else { return }
        down.encode(commandBuffer: buffer, sourceTexture: source, destinationTexture: small)
        keep.encode(commandBuffer: buffer, sourceTexture: small, destinationTexture: bright)
        blur.encode(commandBuffer: buffer, sourceTexture: bright, destinationTexture: soft)
        wide.encode(commandBuffer: buffer, sourceTexture: bright, destinationTexture: softer)
        let plain = Self.plain(context.targetColorTexture), target = plain ?? context.targetColorTexture
        var encode = plain != nil
        guard let step = buffer.makeComputeCommandEncoder() else { return }
        step.setComputePipelineState(mix)
        for (i, t) in [source, soft, softer, target].enumerated() { step.setTexture(t, index: i) }
        step.setBytes(&encode, length: MemoryLayout<Bool>.size, index: 0)
        let w = mix.threadExecutionWidth, h = mix.maxTotalThreadsPerThreadgroup / w
        step.dispatchThreadgroups(MTLSize(width: (target.width + w - 1) / w, height: (target.height + h - 1) / h, depth: 1), threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
        step.endEncoding()
    }
}

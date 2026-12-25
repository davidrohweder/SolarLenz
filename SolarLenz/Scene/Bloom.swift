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
    private var add: MPSImageAdd?
    private var up: MPSImageBilinearScale?
    private var small: MTLTexture?, bright: MTLTexture?, soft: MTLTexture?, softer: MTLTexture?, sum: MTLTexture?, full: MTLTexture?

    static func attach(to view: ARView) {
        guard let device = MTLCreateSystemDefaultDevice(), MPSSupportsMTLDevice(device) else { return }
        let bloom = Bloom()
        view.renderCallbacks.prepareWithDevice = { device in bloom.prepare(device) }
        view.renderCallbacks.postProcess = { context in bloom.draw(context) }
    }

    private func prepare(_ device: MTLDevice) {
        down = MPSImageBilinearScale(device: device)
        up = MPSImageBilinearScale(device: device)
        keep = MPSImageThresholdToZero(device: device, thresholdValue: 0.78, linearGrayColorTransform: nil)
        blur = MPSImageGaussianBlur(device: device, sigma: 5)
        wide = MPSImageGaussianBlur(device: device, sigma: 18)
        add = MPSImageAdd(device: device)
        add?.primaryScale = 1
    }

    private func texture(_ context: ARView.PostProcessContext, divide: Int) -> MTLTexture? {
        let source = context.sourceColorTexture
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: max(1, source.width / divide),
                                                         height: max(1, source.height / divide), mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        return context.device.makeTexture(descriptor: d)
    }

    private func draw(_ context: ARView.PostProcessContext) {
        let source = context.sourceColorTexture, target = context.compatibleTargetTexture!, buffer = context.commandBuffer
        if full?.width != source.width || full?.height != source.height {
            small = texture(context, divide: 4)
            bright = texture(context, divide: 4)
            soft = texture(context, divide: 4)
            softer = texture(context, divide: 4)
            sum = texture(context, divide: 4)
            full = texture(context, divide: 1)
        }
        guard let small, let bright, let soft, let softer, let sum, let full, let down, let keep, let blur, let wide, let add, let up else { return }
        down.encode(commandBuffer: buffer, sourceTexture: source, destinationTexture: small)
        keep.encode(commandBuffer: buffer, sourceTexture: small, destinationTexture: bright)
        blur.encode(commandBuffer: buffer, sourceTexture: bright, destinationTexture: soft)
        wide.encode(commandBuffer: buffer, sourceTexture: bright, destinationTexture: softer)
        add.secondaryScale = 0.9
        add.encode(commandBuffer: buffer, primaryTexture: soft, secondaryTexture: softer, destinationTexture: sum)
        up.encode(commandBuffer: buffer, sourceTexture: sum, destinationTexture: full)
        add.secondaryScale = 0.55
        add.encode(commandBuffer: buffer, primaryTexture: source, secondaryTexture: full, destinationTexture: target)
    }
}

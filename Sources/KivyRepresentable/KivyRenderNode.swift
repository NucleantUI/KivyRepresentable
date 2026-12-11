//
//  KivyRenderNode.swift
//  KivyRepresentable
//
//  NucleantUI's node with Kivy's case added — what a `KivyApp`'s windows
//  render with.
//

import CVulkan
import NucleantVulkan
import NucleantThorVG
import NucleantSkia
import NucleantUI

public final class KivyRenderNode: NucleantContainerNode, @unchecked Sendable {

    public enum Context: NucleantNodeContext {
        public typealias Node = KivyRenderNode

        case thor(ThorShaderNode<KivyRenderNode>)
        case skia(SkiaShaderNode<KivyRenderNode>)
        case compute(ComputeShaderNode<KivyRenderNode>)
        case vertexShader(VertFragShaderNode<KivyRenderNode>)
        case image(ImageNode<KivyRenderNode>)
        case externalTexture(ExternalTextureNode<KivyRenderNode>)
        case renderTexture(RenderTextureNode<KivyRenderNode>)

        case kivy(KivyShaderNode<KivyRenderNode>)
    }

    public let id: Int
    public let context: Context
    public var needsRender: Bool = true
    public var compositeRect: SIMD4<Double>?
    public var compositeScissor: SIMD4<Double>?
    public var compositesToWindow: Bool = true

    public init(id: Int, context: Context) {
        self.id = id
        self.context = context
    }

    public func observeContext() {
        switch context {
        case .thor(let node): observe(node)
        case .skia(let node): observe(node)
        case .compute(let node): observe(node)
        case .vertexShader(let node): observe(node)
        case .image(let node): observe(node)
        case .externalTexture(let node): observe(node)
        case .renderTexture(let node): observe(node)
        case .kivy(let node): observe(node)
        }
    }

    public func update(device: Device, cmd: VkCommandBuffer) {
        guard needsRender else { return }
        switch context {
        case .thor(let node): node.update(device, slot: self, cmd: cmd)
        case .skia(let node): node.update(device, slot: self, cmd: cmd)
        case .compute(let node): node.update(device, slot: self, cmd: cmd)
        case .vertexShader(let node): node.update(device, slot: self, cmd: cmd)
        case .image(let node): node.update(device, slot: self, cmd: cmd)
        case .externalTexture(let node): node.update(device, slot: self, cmd: cmd)
        case .renderTexture(let node): node.update(device, slot: self, cmd: cmd)
        case .kivy(let node): node.update(device, slot: self, cmd: cmd)
        }
        needsRender = false
    }

    public func destroyResources(device: Device) {
        switch context {
        case .thor(let node): node.destroyResources(device)
        case .skia(let node): node.destroyResources(device)
        case .compute(let node): node.destroyResources(device)
        case .vertexShader(let node): node.destroyResources(device)
        case .image(let node): node.destroyResources(device)
        case .externalTexture(let node): node.destroyResources(device)
        case .renderTexture(let node): node.destroyResources(device)
        case .kivy(let node): node.destroyResources(device)
        }
    }

    public func getImageView() -> VkImageView? {
        guard compositesToWindow else { return nil }
        switch context {
        case .thor(let node): return node.imageView
        case .skia(let node): return node.imageView
        case .compute(let node): return node.imageView
        case .vertexShader(let node): return node.imageView
        case .image(let node): return node.imageView
        case .externalTexture(let node): return node.imageView
        case .renderTexture(let node): return node.imageView
        case .kivy(let node): return node.imageView
        }
    }

    public func resizeToFitWindow(width: Int, height: Int, device: Device) {
        guard compositesToWindow && compositeRect == nil else { return }
        switch context {
        case .thor(let node): device.resizeThorNode(node, id: id, width: width, height: height)
        case .skia(let node): device.resizeSkiaNode(node, id: id, width: width, height: height)
        case .compute, .vertexShader, .image, .externalTexture, .renderTexture, .kivy: break
        }
    }
}

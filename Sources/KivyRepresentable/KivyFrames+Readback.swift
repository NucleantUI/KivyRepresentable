//
//  KivyFrames+Readback.swift
//  KivyRepresentable
//
//  Kivy's frames to a `KivyAppView` by way of the CPU, on any platform:
//  Kivy presents into a BGRA8 image of its own, which is read back and
//  written into the view's texture as pixels (`ViewTexture.write(bgra:)`).
//  What platforms without a GPU-to-GPU hand-over of their own use
//  (KivyFrames+Other.swift).
//

@preconcurrency import CVulkan
import NucleantUI

/// A BGRA8 image, `width` x `height` pixels, that Kivy presents into
/// (`KivyGL.present`: framebuffer 0 flipped and converted, row 0 on top),
/// and the host-visible buffer it is read back through.
final class KivyReadbackFrames {
    let width: Int
    let height: Int

    private let target: GLImage
    private let device: KivyGLDevice
    private let buffer: VkBuffer
    private let bufferMemory: VkDeviceMemory
    private let mapped: UnsafeMutableRawPointer

    init(device: KivyGLDevice, width: Int, height: Int) throws {
        let width = max(1, width), height = max(1, height)
        let target = try GLImage(
            device: device, width: width, height: height, format: VK_FORMAT_B8G8R8A8_UNORM,
            usage: VkImageUsageFlags(
                VK_IMAGE_USAGE_TRANSFER_DST_BIT.rawValue | VK_IMAGE_USAGE_TRANSFER_SRC_BIT.rawValue
                    | VK_IMAGE_USAGE_SAMPLED_BIT.rawValue
            ),
            aspect: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue)
        )

        var info = VkBufferCreateInfo()
        info.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO
        info.size = VkDeviceSize(width * height * 4)
        info.usage = VkBufferUsageFlags(VK_BUFFER_USAGE_TRANSFER_DST_BIT.rawValue)
        info.sharingMode = VK_SHARING_MODE_EXCLUSIVE
        var created: VkBuffer?
        guard vkCreateBuffer(device.device, &info, nil, &created) == VK_SUCCESS, let buffer = created else {
            target.destroy()
            throw KivyGLError.buffer
        }
        var requirements = VkMemoryRequirements()
        vkGetBufferMemoryRequirements(device.device, buffer, &requirements)
        let memory: VkDeviceMemory
        do {
            memory = try device.allocate(requirements, properties: VkMemoryPropertyFlags(
                VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT.rawValue | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT.rawValue
            ))
        } catch {
            vkDestroyBuffer(device.device, buffer, nil)
            target.destroy()
            throw error
        }
        vkBindBufferMemory(device.device, buffer, memory, 0)
        var pointer: UnsafeMutableRawPointer?
        guard vkMapMemory(device.device, memory, 0, VkDeviceSize(VK_WHOLE_SIZE), 0, &pointer) == VK_SUCCESS, let pointer else {
            vkFreeMemory(device.device, memory, nil)
            vkDestroyBuffer(device.device, buffer, nil)
            target.destroy()
            throw KivyGLError.memory
        }

        self.width = width
        self.height = height
        self.target = target
        self.device = device
        self.buffer = buffer
        self.bufferMemory = memory
        self.mapped = pointer
    }

    /// Kivy's every submission is waited for (`GLFrame.submit`), and so is
    /// every readback, so nothing on the device still uses these.
    deinit {
        vkUnmapMemory(device.device, bufferMemory)
        vkFreeMemory(device.device, bufferMemory, nil)
        vkDestroyBuffer(device.device, buffer, nil)
        target.destroy()
    }

    /// Points the presents of `surface` (a window.s framebuffer 0) here.
    func takePresents(into surface: KivyGLSurface) {
        surface.presentTarget = (target.image, width, height, VK_IMAGE_LAYOUT_UNDEFINED)
        surface.presentCopyTarget = nil
    }

    /// The last frame Kivy presented, into the view's texture. False when
    /// the texture took none (the window is in the background).
    @MainActor
    func write(into texture: ViewTexture<NucleantRenderNode>) -> Bool {
        readBack()
        return texture.write(bgra: mapped, width: width, height: height, bytesPerRow: width * 4)
    }

    /// The image's pixels, BGRA rows top first, tightly packed.
    func pixels() -> [UInt8] {
        readBack()
        return [UInt8](UnsafeRawBufferPointer(start: mapped, count: width * height * 4))
    }

    /// The image into the buffer. `KivyGL.present` leaves the image ready to
    /// sample, and this leaves it so again.
    private func readBack() {
        let image = target.image
        let buffer = buffer
        let width = width, height = height
        device.submitAndWait { cmd in
            Self.barrier(cmd, image, from: VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, to: VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL)
            var region = VkBufferImageCopy()
            region.imageSubresource = VkImageSubresourceLayers(
                aspectMask: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue),
                mipLevel: 0, baseArrayLayer: 0, layerCount: 1
            )
            region.imageExtent = VkExtent3D(width: UInt32(width), height: UInt32(height), depth: 1)
            vkCmdCopyImageToBuffer(cmd, image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, buffer, 1, &region)
            Self.barrier(cmd, image, from: VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, to: VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL)
        }
    }

    private static func barrier(_ cmd: VkCommandBuffer, _ image: VkImage, from: VkImageLayout, to: VkImageLayout) {
        var barrier = VkImageMemoryBarrier()
        barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER
        let shaderRead = VkAccessFlags(VK_ACCESS_SHADER_READ_BIT.rawValue)
        let transferRead = VkAccessFlags(VK_ACCESS_TRANSFER_READ_BIT.rawValue)
        barrier.srcAccessMask = from == VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL ? transferRead : shaderRead
        barrier.dstAccessMask = to == VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL ? transferRead : shaderRead
        barrier.oldLayout = from
        barrier.newLayout = to
        barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED
        barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED
        barrier.image = image
        barrier.subresourceRange = VkImageSubresourceRange(
            aspectMask: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue),
            baseMipLevel: 0, levelCount: 1, baseArrayLayer: 0, layerCount: 1
        )
        let stage = VkPipelineStageFlags(VK_PIPELINE_STAGE_TRANSFER_BIT.rawValue | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT.rawValue)
        vkCmdPipelineBarrier(cmd, stage, stage, 0, 0, nil, 0, nil, 1, &barrier)
    }
}

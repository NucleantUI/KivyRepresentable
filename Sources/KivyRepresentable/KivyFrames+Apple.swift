//
//  KivyFrames+Apple.swift
//  KivyRepresentable
//
//  macOS and iOS: Kivy's frames reach a `KivyAppView` as an IOSurface, GPU
//  to GPU — the way a `TextureSource` hands over what it renders on a GPU
//  device of its own. Kivy presents into an image of its own and copies that
//  into a VkImage made over the surface on its device
//  (`VK_EXT_metal_objects`); once the present has finished, the view's
//  texture copies the surface (`ViewTexture.write(ioSurface:)`).
//

#if os(macOS) || os(iOS)
import IOSurface
@preconcurrency import CVulkan
import NucleantUI

/// Where Kivy presents on this platform.
typealias KivyFrames = KivySurfaceFrames

/// A BGRA8 IOSurface, `width` x `height` pixels, the VkImage over it, and
/// the image Kivy presents into first (`KivyGL.present` blits framebuffer 0
/// into it flipped and converted: row 0 on top, as the view's texture has
/// it, then copies it into the surface). The blit can't go into the surface
/// image itself: that one is linear, and MoltenVK blits into a linear image
/// only unflipped and unscaled.
final class KivySurfaceFrames {
    let width: Int
    let height: Int
    let surface: IOSurfaceRef

    private let target: GLImage
    private let surfaceImage: VkImage
    private let device: KivyGLDevice
    private let memory: VkDeviceMemory

    init(device: KivyGLDevice, width: Int, height: Int) throws {
        let width = max(1, width), height = max(1, height)
        let properties: [CFString: Any] = [
            kIOSurfaceWidth: width,
            kIOSurfaceHeight: height,
            kIOSurfaceBytesPerElement: 4,
            kIOSurfacePixelFormat: 0x4247_5241, // 'BGRA'
        ]
        guard let surface = IOSurfaceCreate(properties as CFDictionary) else { throw KivyGLError.image }

        let target = try GLImage(
            device: device, width: width, height: height, format: VK_FORMAT_B8G8R8A8_UNORM,
            usage: VkImageUsageFlags(
                VK_IMAGE_USAGE_TRANSFER_DST_BIT.rawValue | VK_IMAGE_USAGE_TRANSFER_SRC_BIT.rawValue
                    | VK_IMAGE_USAGE_SAMPLED_BIT.rawValue
            ),
            aspect: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue)
        )

        // `VkImportMetalIOSurfaceInfoEXT` laid out by hand (sType@0,
        // pNext@8, ioSurface@16): its surface field is typed differently
        // depending on how the header was read.
        let importInfo = UnsafeMutableRawPointer.allocate(byteCount: 24, alignment: MemoryLayout<UInt>.alignment)
        defer { importInfo.deallocate() }
        importInfo.initializeMemory(as: UInt8.self, repeating: 0, count: 24)
        importInfo.storeBytes(of: VK_STRUCTURE_TYPE_IMPORT_METAL_IO_SURFACE_INFO_EXT.rawValue, toByteOffset: 0, as: UInt32.self)
        importInfo.storeBytes(of: UInt(bitPattern: Unmanaged.passUnretained(surface).toOpaque()), toByteOffset: 16, as: UInt.self)

        // Linear: an IOSurface's layout is the surface's, not the driver's.
        var info = VkImageCreateInfo()
        info.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO
        info.pNext = UnsafeRawPointer(importInfo)
        info.imageType = VK_IMAGE_TYPE_2D
        info.format = VK_FORMAT_B8G8R8A8_UNORM
        info.extent = VkExtent3D(width: UInt32(width), height: UInt32(height), depth: 1)
        info.mipLevels = 1
        info.arrayLayers = 1
        info.samples = VK_SAMPLE_COUNT_1_BIT
        info.tiling = VK_IMAGE_TILING_LINEAR
        info.usage = VkImageUsageFlags(VK_IMAGE_USAGE_TRANSFER_DST_BIT.rawValue)
        info.sharingMode = VK_SHARING_MODE_EXCLUSIVE
        info.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED
        var created: VkImage?
        guard vkCreateImage(device.device, &info, nil, &created) == VK_SUCCESS, let surfaceImage = created else {
            target.destroy()
            throw KivyGLError.image
        }
        // The surface backs the image; the allocation only satisfies
        // Vulkan's bind-before-use rule.
        var requirements = VkMemoryRequirements()
        vkGetImageMemoryRequirements(device.device, surfaceImage, &requirements)
        let memory: VkDeviceMemory
        do {
            memory = try device.allocate(requirements, properties: VkMemoryPropertyFlags(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT.rawValue))
        } catch {
            vkDestroyImage(device.device, surfaceImage, nil)
            target.destroy()
            throw error
        }
        vkBindImageMemory(device.device, surfaceImage, memory, 0)

        self.width = width
        self.height = height
        self.surface = surface
        self.target = target
        self.surfaceImage = surfaceImage
        self.device = device
        self.memory = memory
    }

    /// Kivy's every submission is waited for (`GLFrame.submit`), so nothing
    /// on its device still uses the images.
    deinit {
        vkDestroyImage(device.device, surfaceImage, nil)
        vkFreeMemory(device.device, memory, nil)
        target.destroy()
    }

    /// Points the presents of `surface` (a window.s framebuffer 0) here.
    func takePresents(into surface: KivyGLSurface) {
        surface.presentTarget = (target.image, width, height, VK_IMAGE_LAYOUT_UNDEFINED)
        surface.presentCopyTarget = surfaceImage
    }

    /// The last frame Kivy presented, into the view's texture. False when
    /// the texture took none (the window is in the background).
    @MainActor
    func write(into texture: ViewTexture<NucleantRenderNode>) -> Bool {
        texture.write(ioSurface: Unmanaged.passUnretained(surface).toOpaque())
    }

    /// The surface's pixels, BGRA rows top first, tightly packed.
    func pixels() -> [UInt8] {
        IOSurfaceLock(surface, .readOnly, nil)
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let base = IOSurfaceGetBaseAddress(surface)
        let stride = IOSurfaceGetBytesPerRow(surface)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { out in
            for row in 0..<height {
                out.baseAddress!.advanced(by: row * width * 4)
                    .copyMemory(from: base.advanced(by: row * stride), byteCount: width * 4)
            }
        }
        return pixels
    }
}
#endif

//
//  KivyGLSurface.swift
//  KivyRepresentable
//
//  One window's framebuffer 0 in the one GL context every Kivy app in the
//  process shares (`KivyGL`): what that window's app draws into while the
//  window is current (`KivyGL.makeCurrent`), and where `present` copies it.
//  The rest of GL — textures, buffers, programs, state — is the context's,
//  shared by every app, as it is between GL contexts in one share group.
//

@preconcurrency import CVulkan

public final class KivyGLSurface: @unchecked Sendable {
    var color: GLImage?
    var depthStencil: GLImage?
    var vkFramebuffer: VkFramebuffer?

    /// Where `present` copies framebuffer 0: the image a `KivyAppView`'s
    /// frames are written from (`KivyFrames`).
    var presentTarget: (image: VkImage, width: Int, height: Int, layout: VkImageLayout)?
    /// Where `present` then copies `presentTarget` as it is, in the same
    /// submission: an image the blit can't flip into, such as a linear one
    /// over an IOSurface (KivyFrames+Apple.swift). Its size and format are
    /// the target's.
    var presentCopyTarget: VkImage?

    /// The window's viewport and scissor box while another window is
    /// current; the context's own while this one is.
    var viewport: (x: GLint, y: GLint, width: GLsizei, height: GLsizei) = (0, 0, 0, 0)
    var scissorBox: (x: GLint, y: GLint, width: GLsizei, height: GLsizei) = (0, 0, 0, 0)

    /// Framebuffer 0's size in pixels; zero once destroyed.
    public var width: Int { color?.width ?? 0 }
    public var height: Int { color?.height ?? 0 }

    init() {}
}

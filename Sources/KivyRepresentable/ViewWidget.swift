//
//  ViewWidget.swift
//  KivyRepresentable
//
//  A NucleantUI view drawn into a Kivy texture, for Kivy to show: the
//  other way round from `KivyAppView`.
//
//  The view is laid out by a `ViewHost` of its own and drawn by
//  NucleantUI's `SkiaDisplayRenderer` straight into the Kivy texture's
//  VkImage, on Kivy's device. The renderer's canvas is the texture's Skia
//  surface, the one `KivyGL.drawWithSkia` draws on: no pixels go through
//  the CPU, and Kivy samples the texture as it samples any other.
//
//  The host is the kind every NucleantUI window has, so a change to an
//  `@Observable` property the view read marks that view dirty, as it does
//  in a window. Kivy's `NUIView` (kivy.uix.viewwidget) asks every frame
//  (`update`); a view nothing has marked is not laid out or drawn again.
//
//  What the views draw themselves is drawn: shapes, text, images. A
//  `Shader`, a `.shader` effect, a `TextureView` or a `ThorCanvas` inside
//  has no window engine here to draw it, as in `renderImage` with no window
//  up. Input stays with Kivy.
//

import CKivyNUI
import CVulkan
import NucleantUI
import NucleantSkia
import Observation
@preconcurrency import PySwiftKit
import PySerializing
import PySwiftWrapper

/// A NucleantUI view as Kivy shows it, in a `NUIView`
/// (`kivy.uix.viewwidget`), laid out at whatever size Kivy gives it.
///
/// The model is an `@Observable` class, usually the `@PyClass` Python
/// holds: what Python sets on it, the view shows on Kivy's next frame.
///
/// ```swift
/// @Observable
/// @PyClass(swift_mode: .v6)
/// final class TaskBadge: @unchecked Sendable {
///     @PyProperty var done = 0
///
///     @PyMethod
///     func view() -> ViewWidget {
///         ViewWidget(self) { BadgeView(badge: $0) }
///     }
/// }
/// ```
///
/// ```python
/// from kivy.uix.viewwidget import NUIView
/// badge = TaskBadge()
/// box.add_widget(NUIView(view=badge.view()))
/// badge.done = 3
/// ```
@PyClass(swift_mode: .v6)
public final class ViewWidget: @unchecked Sendable, PySerializable {

    /// Makes the host, the first time Kivy asks for the view.
    private let makeHost: @MainActor () -> ViewHost

    /// The view, laid out under a host of its own, from the first
    /// `update` on: its `@State` and its reads stay between frames.
    private var host: ViewHost?

    /// What the view was last drawn into: the texture's image (by its
    /// serial, never by holding it), its Skia surface, and the renderer
    /// whose canvas that surface is.
    private var target: Target?

    private struct Target {
        let image: Int
        let surface: SkiaSurface
        let renderer: SkiaDisplayRenderer
        let scale: Double
    }

    /// `content` made from `model`. The model is held for as long as the
    /// view is. Sendable, as a `@PyClass` model is: Python sets it, the
    /// view reads it on the main actor.
    public init<Model: Observable & AnyObject & Sendable, Content: View>(
        _ model: Model,
        @ViewBuilder content: @escaping @MainActor (Model) -> Content
    ) {
        makeHost = { ViewHost(root: content(model)) }
    }

    /// Python holds a reference of its own. Asked by Python, which runs on
    /// the main actor; the pointer is no `Sendable` result, so the closure
    /// sets it, on this thread.
    public func pyPointer() -> PyPointer {
        nonisolated(unsafe) var pointer: PyPointer?
        MainActor.assumeIsolated { pointer = Self.asPyPointer(self) }
        return pointer!
    }

    /// Draws the view into Kivy's texture `texture` (its `id`), laid out
    /// at the texture's size at `scale` pixels per point (Kivy's `dp(1)`),
    /// if it changed since the last time or the texture is a new one. True
    /// when it drew: what shows the texture has to be drawn again.
    ///
    /// The texture's first row is the view's top, the order Kivy's image
    /// data comes in: a texture Kivy flips (`flip_vertical()`) shows it
    /// upright.
    @PyMethod
    public func update(texture: Int, scale: Double) -> Bool {
        MainActor.assumeIsolated {
            do {
                return try draw(texture: texture, scale: scale)
            } catch {
                print("ViewWidget: \(error)")
                return false
            }
        }
    }

    @MainActor
    private func draw(texture: Int, scale: Double) throws -> Bool {
        guard let gl = KivyGL.current, scale > 0, let name = KivyNUIGLuint(exactly: texture) else { return false }
        guard let image = gl.textures[name]?.image else { throw KivySkiaError.noTexture(name) }
        guard image.levels == 1 else { throw KivySkiaError.mipmapped(name) }
        let host = self.host ?? makeHost()
        self.host = host

        // Another texture, or the same one remade (Kivy's texture after a
        // resize, a GL name used again): the renderer draws on its surface,
        // and the view is laid out at its size and drawn whole.
        let drawnInto = target.map {
            $0.image == image.serial && $0.surface === image.skiaSurface && $0.scale == scale
        } ?? false
        if !drawnInto {
            let surface = try surface(of: image, in: gl)
            let node = SkiaShaderNode<NucleantRenderNode>(
                canvas: SkiaVulkanCanvas(context: surface.context, surface: surface),
                width: UInt32(image.width),
                height: UInt32(image.height),
                image: image.image,
                imageView: image.view,
                storageCapable: false
            )
            let renderer = SkiaDisplayRenderer(node: node)
            renderer.scale = scale
            target = Target(image: image.serial, surface: surface, renderer: renderer, scale: scale)
            host.environment.displayScale = scale
            host.renderer = renderer
            host.setSize(Size(width: Double(image.width) / scale, height: Double(image.height) / scale))
            host.invalidate()
        }

        guard host.update(), let surface = image.skiaSurface else { return false }
        // Skia records its GPU work when it flushes, so what Kivy recorded
        // so far (an upload into this texture) still goes to the queue
        // ahead of it, and the layout Skia transitions from is the one the
        // image is in now. It leaves the image a color attachment, which
        // the GL frame's own barrier takes it from when Kivy samples it.
        gl.frame.submit()
        surface.notifyLayout(image.layout.rawValue)
        guard surface.flush(finalLayout: VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL.rawValue) else {
            throw KivySkiaError.flush
        }
        image.layout = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL
        return true
    }

    /// The image's Skia surface: the one it has, or one made now and kept
    /// on it, as Skia drawing into a texture keeps it.
    @MainActor
    private func surface(of image: GLImage, in gl: KivyGL) throws -> SkiaSurface {
        if let surface = image.skiaSurface { return surface }
        let context = try gl.skiaContext ?? gl.device.makeSkiaContext()
        gl.skiaContext = context
        let surface = try SkiaSurface(
            context: context,
            vkImage: image.image,
            width: image.width,
            height: image.height,
            format: image.format.rawValue,
            layout: image.layout.rawValue,
            usageFlags: UInt32(KivyGL.colorUsage),
            queueFamilyIndex: gl.device.queueFamilyIndex
        )
        image.skiaSurface = surface
        return surface
    }
}

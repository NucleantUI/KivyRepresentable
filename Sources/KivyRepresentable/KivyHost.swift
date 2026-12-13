//
//  KivyHost.swift
//  KivyRepresentable
//
//  The host end of the shared C api: what Kivy's `nui` windows talk to.
//
//  One host per process (`KivyHost`): it registers before Python starts,
//  owns the one GL context every Kivy app draws in, and draws text and
//  images for Kivy's providers. Each Kivy app runs in a window of its own
//  (`KivyHostWindow`): its framebuffer 0 in that context, its metrics, its
//  input and its ticks — so any number of apps run side by side in the
//  same Python.
//

import CKivyNUI

public final class KivyHost: @unchecked Sendable {

    public let library: KivyNUILibrary
    public let device: KivyGLDevice

    /// The one GL context of every window's app, made when the first
    /// window asks for its own; each window draws into its own framebuffer
    /// 0 in it (`KivyGLSurface`).
    public private(set) var gl: KivyGL?

    /// Text and images for Kivy's `nui` providers, drawn into its textures.
    public let providers = KivyProviders()

    /// The registered host, kept alive while registered: the C side holds
    /// it unretained.
    nonisolated(unsafe) private static var registered: KivyHost?

    /// The host registered with the shared C api, if one is.
    public static var current: KivyHost? { registered }

    public init(library: KivyNUILibrary, device: KivyGLDevice) {
        self.library = library
        self.device = device
    }

    /// Registers with the shared C api. Call before Kivy's window is
    /// imported.
    public func register() {
        Self.registered?.unregister()
        Self.registered = self
        var host = KivyNUIHost()
        host.context = Unmanaged.passUnretained(self).toOpaque()
        host.gl = UnsafePointer(KivyGL.table)
        host.text_extents = { context, font, utf8, width, height in
            guard let font, let utf8,
                  let size = KivyHost.from(context).providers.extents(font.pointee, String(cString: utf8))
            else { return false }
            width?.pointee = size.width
            height?.pointee = size.height
            return true
        }
        host.font_metrics = { context, font, ascent, descent in
            guard let font, let metrics = KivyHost.from(context).providers.metrics(font.pointee) else { return false }
            ascent?.pointee = metrics.ascent
            descent?.pointee = metrics.descent
            return true
        }
        host.draw_text = { context, texture, width, height, runs, count in
            let host = KivyHost.from(context)
            guard let gl = host.gl else { return false }
            do {
                try host.providers.drawText(
                    UnsafeBufferPointer(start: runs, count: runs == nil ? 0 : Int(max(0, count))),
                    texture: texture, width: Int(width), height: Int(height), gl: gl
                )
                return true
            } catch {
                return false
            }
        }
        host.image_size = { context, data, size, width, height in
            guard let data,
                  let image = KivyHost.from(context).providers.imageSize(UnsafeRawBufferPointer(start: data, count: size))
            else { return false }
            width?.pointee = image.width
            height?.pointee = image.height
            return true
        }
        host.draw_image = { context, texture, width, height, data, size in
            let host = KivyHost.from(context)
            guard let gl = host.gl, let data else { return false }
            return (try? host.providers.drawImage(
                UnsafeRawBufferPointer(start: data, count: size),
                texture: texture, width: Int(width), height: Int(height), gl: gl
            )) ?? false
        }
        host.image_pixels = { context, data, size, out, outSize in
            guard let data, let out else { return false }
            return KivyHost.from(context).providers.imagePixels(
                UnsafeRawBufferPointer(start: data, count: size),
                into: UnsafeMutableRawBufferPointer(start: out, count: outSize)
            )
        }
        library.setHost(&host)
    }

    /// Takes the host off the shared C api. Its windows' owners close them.
    public func unregister() {
        guard Self.registered === self else { return }
        library.setHost(nil)
        if KivyGL.current === gl { KivyGL.current = nil }
        gl = nil
        Self.registered = nil
    }

    private static func from(_ context: UnsafeMutableRawPointer?) -> KivyHost {
        Unmanaged<KivyHost>.fromOpaque(context!).takeUnretainedValue()
    }

    /// A window for one Kivy app, `metrics` its size. Kivy runs the app in
    /// it once given its `address` (`KivyLauncher.runApp`).
    public func openWindow(metrics: KivyNUIWindowMetrics) -> KivyHostWindow? {
        KivyHostWindow(host: self, metrics: metrics)
    }

    /// The context, made the first time a window asks for one.
    func context() throws -> KivyGL {
        if let gl { return gl }
        let gl = try KivyGL(device: device)
        self.gl = gl
        KivyGL.current = gl
        return gl
    }
}

/// One Kivy app's window: the host's side of a `KivyNUIWindow`.
public final class KivyHostWindow: @unchecked Sendable {

    public let host: KivyHost

    /// The window as Kivy sees it; `resize` changes it.
    public private(set) var metrics: KivyNUIWindowMetrics

    /// The window's framebuffer 0, while its Kivy window has a GL context.
    public private(set) var surface: KivyGLSurface?

    /// Called with the window's framebuffer 0 as Kivy's window gets it,
    /// before Kivy draws into it — where a `KivyAppView` points its
    /// presents at its frames (`KivyFrames`).
    public var onContextCreated: ((KivyGLSurface) -> Void)?
    /// After each of Kivy's frames has been submitted.
    public var onPresent: (() -> Void)?
    public var onTitle: ((String) -> Void)?
    public var onCursor: ((KivyNUICursor) -> Void)?
    public var onCursorVisible: ((Bool) -> Void)?
    public var onShowKeyboard: (() -> Void)?
    public var onHideKeyboard: (() -> Void)?
    /// Kivy stopped (App.stop / Window.close).
    public var onRequestClose: (() -> Void)?

    /// The C api's window, until `close`.
    private var window: OpaquePointer?

    /// The window's address, which Kivy is given to run an app in it
    /// (window_nui.py `run_app`). Zero once closed.
    public var address: UInt { UInt(bitPattern: window) }

    init?(host: KivyHost, metrics: KivyNUIWindowMetrics) {
        self.host = host
        self.metrics = metrics
        var table = KivyNUIWindowHost()
        table.context = Unmanaged.passUnretained(self).toOpaque()
        table.create_gl_context = { context in
            KivyHostWindow.from(context).createContext()
        }
        table.destroy_gl_context = { context in
            KivyHostWindow.from(context).destroyContext()
        }
        table.make_current = { context in
            KivyHostWindow.from(context).makeCurrent()
        }
        table.present = { context in
            KivyHostWindow.from(context).present()
        }
        table.get_window_metrics = { context, out in
            out?.pointee = KivyHostWindow.from(context).metrics
        }
        table.set_title = { context, utf8 in
            KivyHostWindow.from(context).onTitle?(utf8.map { String(cString: $0) } ?? "")
        }
        table.set_system_cursor = { context, cursor in
            KivyHostWindow.from(context).onCursor?(cursor)
        }
        table.set_cursor_visible = { context, visible in
            KivyHostWindow.from(context).onCursorVisible?(visible)
        }
        table.show_keyboard = { context in
            KivyHostWindow.from(context).onShowKeyboard?()
        }
        table.hide_keyboard = { context in
            KivyHostWindow.from(context).onHideKeyboard?()
        }
        table.request_close = { context in
            KivyHostWindow.from(context).onRequestClose?()
        }
        guard let window = host.library.openWindow(&table) else { return nil }
        self.window = window
    }

    deinit {
        close()
    }

    /// Done with the window: Kivy's calls on it reach nothing from now on,
    /// and its framebuffer 0 goes. The app in it stops with its Python side
    /// (`KivyLauncher.closeApp`).
    public func close() {
        destroyContext()
        guard let window else { return }
        host.library.closeWindow(window)
        self.window = nil
    }

    private static func from(_ context: UnsafeMutableRawPointer?) -> KivyHostWindow {
        Unmanaged<KivyHostWindow>.fromOpaque(context!).takeUnretainedValue()
    }

    // MARK: - Kivy's calls

    private func createContext() -> Bool {
        destroyContext()
        do {
            let gl = try host.context()
            let surface = try gl.makeSurface(width: Int(metrics.pixel_width), height: Int(metrics.pixel_height))
            self.surface = surface
            gl.makeCurrent(surface)
            onContextCreated?(surface)
            return true
        } catch {
            return false
        }
    }

    private func destroyContext() {
        guard let surface else { return }
        host.gl?.destroySurface(surface)
        self.surface = nil
    }

    private func present() {
        guard let gl = host.gl, surface != nil else { return }
        makeCurrent()
        gl.present()
        onPresent?()
    }

    // MARK: - The host's calls

    /// Framebuffer 0 is this window's: what Kivy draws into next. Done for
    /// each tick by the C api.
    public func makeCurrent() {
        guard let gl = host.gl, let surface else { return }
        gl.makeCurrent(surface)
        KivyGL.current = gl
    }

    /// One display-sync frame: the app polls its events, runs its clock,
    /// draws and presents.
    public func tick(_ dt: Double) {
        guard let window else { return }
        host.library.tick(window, dt)
    }

    public func push(_ event: KivyNUIEvent) {
        guard let window else { return }
        var event = event
        host.library.pushEvent(window, &event)
    }

    /// The window changed size: its framebuffer 0 follows, and Kivy hears
    /// it the way SDL told it.
    public func resize(_ metrics: KivyNUIWindowMetrics) {
        self.metrics = metrics
        if let gl = host.gl, let surface {
            try? gl.resize(surface, width: Int(metrics.pixel_width), height: Int(metrics.pixel_height))
        }
        var event = KivyNUIEvent()
        event.type = KIVY_NUI_EVENT_WINDOW_RESIZED
        event.window = KivyNUIWindowEvent(data1: metrics.width, data2: metrics.height)
        push(event)
    }

    /// Framebuffer 0 as RGBA rows, bottom row first — Kivy's last frame, as
    /// glReadPixels gives it.
    public func readFramebuffer() -> [UInt8]? {
        guard let gl = host.gl, surface != nil else { return nil }
        makeCurrent()
        let width = Int(metrics.pixel_width), height = Int(metrics.pixel_height)
        let previous = gl.boundFramebuffer
        gl.boundFramebuffer = 0
        defer { gl.boundFramebuffer = previous }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        gl.readPixels(0, 0, GLsizei(width), GLsizei(height), GL.rgba, GL.unsignedByte, &pixels)
        return pixels
    }
}

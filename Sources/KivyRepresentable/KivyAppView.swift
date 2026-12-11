//
//  KivyAppView.swift
//  KivyRepresentable
//
//  A Kivy app as a view, in any window of a `KivyApp`: a `TextureView`
//  whose source is the Kivy session, so it sits in the view tree as any
//  view does — beside other views, under or over them in a `ZStack`,
//  clipped by a scroll view.
//
//    - Kivy renders on a Vulkan device of its own (`KivyGLDevice.headless`),
//      through its GL table, at the view's size in pixels;
//    - it runs on a display-synced clock of its own (`DisplaySync`): each
//      tick is a pass of Kivy's loop, and a pass that draws presents, after
//      which the frame is written into the view's texture (`KivyFrames`:
//      an IOSurface GPU to GPU on Apple, a readback elsewhere). The write is
//      what has the window draw again; an idle Kivy leaves it idle;
//    - the view's input — the pointer and the wheel over it, the keys while
//      it has them — goes to Kivy as SDL's events (KivyInput).
//
//  Kivy runs once per process — one window, one app — so there is one
//  session, started by the first KivyAppView to appear; it shows in one
//  view at a time. A view that leaves the tree stops Kivy's clock; back in
//  the tree, it finds the same session, which ticks again.
//

import CKivyNUI
@preconcurrency import CVulkan
import NucleantSync
import NucleantUI

/// A view running the Python module `module` as `__main__`: a Kivy app,
/// shown in the view's frame.
///
/// ```swift
/// WindowGroup("Editor") {
///     HStack {
///         Sidebar()
///         KivyAppView(module: "playground")
///     }
/// }
/// ```
///
/// It takes whatever space it is offered, so give it a `.frame` where it
/// has nothing to fill. Python is started by `KivyApp` at launch.
@View
public struct KivyAppView {
    let module: String
    @Environment(\.kivyLauncher) var launcher
    @Environment(\.scenePhase) var scenePhase

    public init(module: String, _viewID: ViewID = #viewID) {
        self.module = module
        self._viewID = _viewID
    }

    public var body: some View {
        let session = KivyAppSession.running(module: module)
        TextureView(source: session)
            .onAppear { session.launcher = launcher }
            .onChange(of: scenePhase, initial: true) { session.scenePhase = scenePhase }
    }
}

@MainActor
final class KivyAppSession: TextureSource {
    typealias Node = NucleantRenderNode

    /// The process's Kivy, once a KivyAppView has asked for it.
    static var current: KivyAppSession?

    /// The session every KivyAppView shows: the one running, or a new one
    /// for `module`. Kivy runs one app per process, so a view asking for
    /// another module while one runs shows the one running.
    static func running(module: String) -> KivyAppSession {
        if let current {
            if current.module != module {
                print("KivyAppView: Kivy already runs \(current.module); one Kivy app per process, so not \(module)")
            }
            return current
        }
        let session = KivyAppSession(module: module)
        current = session
        return session
    }

    let module: String
    /// The app's Python, from the view's environment.
    var launcher: KivyLauncher?
    /// Kivy's clock skips its ticks while the window is in the background:
    /// nothing may reach the GPU then.
    var scenePhase: ScenePhase = .active

    /// The view's texture, while a view shows Kivy.
    private(set) var texture: ViewTexture<NucleantRenderNode>?
    /// Kivy's clock, while a view shows it: its `DisplaySync` callback.
    private var clock: Int?
    var isTicking: Bool { clock != nil }

    private var device: KivyGLDevice?
    private var frames: KivyFrames?
    private var host: KivyHost?
    /// The view's input, for Kivy.
    private(set) lazy var input = KivyInput { [weak self] event in self?.host?.push(event) }
    /// What Kivy draws at: the texture's pixels, and its pixels per point.
    private(set) var pixelSize = (width: 0, height: 0)
    private(set) var scale: Double = 1

    init(module: String) {
        self.module = module
    }

    // MARK: - TextureSource

    func textureDidChange(_ texture: ViewTexture<NucleantRenderNode>) {
        self.texture = texture
        follow(texture)
        startClock()
    }

    func textureDidDisappear(_ texture: ViewTexture<NucleantRenderNode>) {
        guard self.texture === texture else { return }
        self.texture = nil
        stopClock()
    }

    func textureInput(_ event: TextureInputEvent) {
        input.handle(event)
    }

    /// Kivy has right clicks of its own.
    func textureSecondaryDown(at point: Point) -> Bool {
        input.secondaryDown(at: point)
        return true
    }

    func textureSecondaryUp(at point: Point) {
        input.secondaryUp(at: point)
    }

    // MARK: - Kivy's clock

    private func startClock() {
        guard clock == nil else { return }
        clock = DisplaySync.newCallback(fps: DisplaySync.maxFPS) { [weak self] dt in
            self?.tick(dt)
        }
    }

    private func stopClock() {
        guard let clock else { return }
        DisplaySync.destroyCallback(fps: DisplaySync.maxFPS, index: clock)
        self.clock = nil
    }

    /// One tick of Kivy's clock: start Kivy the first time, then let it run
    /// a pass of its loop, which presents when it draws (`deliver`).
    private func tick(_ dt: Double) {
        guard texture != nil, scenePhase != .background else { return }
        guard let host else {
            start()
            return
        }
        input.keyboard.readSystemKeyboard()
        host.tick(dt)
    }

    // MARK: - Kivy

    /// The texture's size and scale, for Kivy: a new image to present into
    /// at a new size, and Kivy told of it the way SDL would.
    private func follow(_ texture: ViewTexture<NucleantRenderNode>) {
        let size = (texture.pixelWidth, texture.pixelHeight)
        let scaleChanged = texture.scale != scale
        scale = texture.scale > 0 ? texture.scale : 1
        guard let host, let device else {
            pixelSize = size
            return
        }
        if size != pixelSize {
            pixelSize = size
            do {
                let frames = try KivyFrames(device: device, width: size.0, height: size.1)
                self.frames = frames
                if let gl = host.gl { frames.takePresents(of: gl) }
            } catch {
                print("KivyAppView: Kivy's image at \(size.0) x \(size.1) failed: \(error)")
            }
            host.resize(metrics())
        }
        if scaleChanged {
            try? launcher?.setDensity(scale)
        }
    }

    private func start() {
        guard let launcher else { return }
        guard launcher.isLaunched else {
            print("KivyAppView: no Python; a KivyApp starts it at launch")
            stopClock()
            return
        }
        do {
            let device = try KivyGLDevice.headless()
            let frames = try KivyFrames(device: device, width: pixelSize.width, height: pixelSize.height)

            // Where the app has the C api compiled in (the browser), the host
            // registers before Kivy is imported at all — so Kivy's text and
            // image providers, picked at its first import, see a host. Where
            // it is libCKivyNUI, Kivy's modules load it, so they come first.
            let library: KivyNUILibrary
            if let linked = KivyNUILibrary.linkedIntoTheApp() {
                library = linked
            } else {
                try launcher.importModule("kivy.graphics.ngl_backend.ngl_nui")
                library = try KivyNUILibrary.loadedByKivy()
            }
            let host = KivyHost(library: library, device: device, metrics: metrics())
            host.onContextCreated = { [weak self] gl in
                MainActor.assumeIsolated {
                    guard let frames = self?.frames else { return }
                    frames.takePresents(of: gl)
                }
            }
            host.onPresent = { [weak self] in
                MainActor.assumeIsolated { self?.deliver() }
            }
            host.register()
            input.keyboard.connectSystemKeyboard(host)

            self.device = device
            self.frames = frames
            self.host = host
            try launcher.setDensity(scale)
            try launcher.runModule(module)
        } catch {
            print("KivyAppView: \(error)")
            stopClock()
        }
    }

    /// Kivy presented, and its frame has finished: into the view's texture.
    private func deliver() {
        guard let texture, let frames else { return }
        _ = frames.write(into: texture)
    }

    /// The view as Kivy sees its window, in points, from its pixels.
    private func metrics() -> KivyNUIWindowMetrics {
        KivyNUIWindowMetrics(
            width: Int32((Double(pixelSize.width) / scale).rounded()),
            height: Int32((Double(pixelSize.height) / scale).rounded()),
            pixel_width: Int32(pixelSize.width), pixel_height: Int32(pixelSize.height),
            density: Float(scale), dpi: Float(96 * scale)
        )
    }
}

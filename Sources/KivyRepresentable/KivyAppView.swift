//
//  KivyAppView.swift
//  KivyRepresentable
//
//  A Kivy app as a view, in any window of a `KivyApp`: a `TextureView`
//  whose source is the view's own Kivy app, so it sits in the view tree as
//  any view does — beside other views, under or over them in a `ZStack`,
//  clipped by a scroll view.
//
//    - every `KivyAppView` runs an app of its own: a Kivy window of its own
//      (`KivyHostWindow`) and, on Kivy's side, its own `Window`, clock,
//      event loop, kv rules and `App` (window_nui.py `run_app`), all in the
//      one Python the `KivyApp` launched. Two views of the same module are
//      two apps;
//    - every app draws in the one GL context of the process (`KivyHost`,
//      on a Vulkan device of its own), each into its window's framebuffer
//      0, at its view's size in pixels;
//    - each runs on a display-synced clock of its own (`DisplaySync`): each
//      tick is a pass of its app's loop, and a pass that draws presents,
//      after which the frame is written into the view's texture
//      (`KivyFrames`: an IOSurface GPU to GPU on Apple, a readback
//      elsewhere). The write is what has the window draw again; an idle app
//      leaves it idle;
//    - the view's input — the pointer and the wheel over it, the keys while
//      it has them — goes to its app as SDL's events (KivyInput).
//
//  The app belongs to the view's state: a view that leaves the tree stops
//  its app's clock, and back in the tree the same app ticks again; when the
//  view's state goes, so does its app (`App.stop`, its window closed).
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
///         KivyAppView(module: "showcase")
///     }
/// }
/// ```
///
/// Each view runs an app of its own, side by side with the others in the
/// same Python. It takes whatever space it is offered, so give it a
/// `.frame` where it has nothing to fill. Python is started by `KivyApp`
/// at launch.
@View
public struct KivyAppView {
    let module: String
    @State private var session: KivyAppSession
    @Environment(\.kivyLauncher) var launcher
    @Environment(\.scenePhase) var scenePhase

    public init(module: String, _viewID: ViewID = #viewID) {
        self.module = module
        self._viewID = _viewID
        self.session = KivyAppSession(module: module)
    }

    public var body: some View {
        TextureView(source: session)
            .onAppear { session.launcher = launcher }
            .onChange(of: scenePhase, initial: true) { session.scenePhase = scenePhase }
    }
}

/// One `KivyAppView`'s Kivy app: its window and its clock.
@MainActor
final class KivyAppSession: TextureSource {
    typealias Node = NucleantRenderNode

    /// The host every app draws through, made when the first one starts.
    private static var host: KivyHost?

    let module: String
    /// The app's Python, from the view's environment.
    var launcher: KivyLauncher?
    /// Kivy's clock skips its ticks while the window is in the background:
    /// nothing may reach the GPU then.
    var scenePhase: ScenePhase = .active

    /// The view's texture, while the view shows its app.
    private(set) var texture: ViewTexture<NucleantRenderNode>?
    /// The app's clock, while the view shows it: its `DisplaySync` callback.
    private var clock: Int?
    var isTicking: Bool { clock != nil }

    /// The app's window, from its start on.
    private(set) var window: KivyHostWindow?
    private var frames: KivyFrames?
    /// The view's input, for its app.
    private(set) lazy var input = KivyInput { [weak self] event in self?.window?.push(event) }
    /// What the app draws at: the texture's pixels, and its pixels per point.
    private(set) var pixelSize = (width: 0, height: 0)
    private(set) var scale: Double = 1

    init(module: String) {
        self.module = module
    }

    /// The view's state is gone: so is its app.
    isolated deinit {
        stopClock()
        guard let window else { return }
        let address = window.address
        do {
            try launcher?.closeApp(window: address)
        } catch {
            print("KivyAppView: closing \(module): \(error)")
        }
        window.close()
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

    // MARK: - The app's clock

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

    /// One tick of the app's clock: start the app the first time, then let
    /// it run a pass of its loop, which presents when it draws (`deliver`).
    private func tick(_ dt: Double) {
        guard texture != nil, scenePhase != .background else { return }
        guard let window else {
            start()
            return
        }
        input.keyboard.readSystemKeyboard()
        window.tick(dt)
    }

    // MARK: - Kivy

    /// The texture's size and scale, for the app: a new image to present
    /// into at a new size, and Kivy told of it the way SDL would.
    private func follow(_ texture: ViewTexture<NucleantRenderNode>) {
        let size = (texture.pixelWidth, texture.pixelHeight)
        let scaleChanged = texture.scale != scale
        scale = texture.scale > 0 ? texture.scale : 1
        guard let window, let host = Self.host else {
            pixelSize = size
            return
        }
        if size != pixelSize {
            pixelSize = size
            do {
                let frames = try KivyFrames(device: host.device, width: size.0, height: size.1)
                self.frames = frames
                if let surface = window.surface { frames.takePresents(into: surface) }
            } catch {
                print("KivyAppView: \(module)'s image at \(size.0) x \(size.1) failed: \(error)")
            }
            window.resize(metrics())
        }
        if scaleChanged {
            try? launcher?.setDensity(scale)
        }
    }

    /// The host every app draws through, registered the first time — or
    /// the one already registered (a `KivyWidgetView`'s): the process has
    /// one.
    private func sharedHost(_ launcher: KivyLauncher) throws -> KivyHost {
        if let host = Self.host ?? KivyHost.current {
            Self.host = host
            return host
        }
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
        let host = KivyHost(library: library, device: try KivyGLDevice.headless())
        host.register()
        Self.host = host
        return host
    }

    private func start() {
        guard let launcher else { return }
        guard launcher.isLaunched else {
            print("KivyAppView: no Python; a KivyApp starts it at launch")
            stopClock()
            return
        }
        do {
            let host = try sharedHost(launcher)
            guard let window = host.openWindow(metrics: metrics()) else {
                print("KivyAppView: no window for \(module)")
                stopClock()
                return
            }
            let frames = try KivyFrames(device: host.device, width: pixelSize.width, height: pixelSize.height)
            window.onContextCreated = { [weak self] surface in
                MainActor.assumeIsolated {
                    self?.frames?.takePresents(into: surface)
                }
            }
            window.onPresent = { [weak self] in
                MainActor.assumeIsolated { self?.deliver() }
            }
            input.keyboard.connectSystemKeyboard(window)

            self.window = window
            self.frames = frames
            try launcher.setDensity(scale)
            try launcher.runApp(module, window: window.address)
        } catch {
            print("KivyAppView: \(module): \(error)")
            stopClock()
        }
    }

    /// The app presented, and its frame has finished: into the view's
    /// texture.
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

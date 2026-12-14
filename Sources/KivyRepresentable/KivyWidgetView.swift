//
//  KivyWidgetView.swift
//  KivyRepresentable
//
//  A Kivy widget as a view, with no Kivy App around it: an instance of a
//  widget class, or the root widget of kv text, shown in a `TextureView`
//  like any view — beside other views, under or over them in a `ZStack`.
//
//    - every `KivyWidgetView` has a Kivy window of its own
//      (`KivyHostWindow`) and, on Kivy's side, a context of its own: its
//      own `Window`, clock, event loop and kv rules (window_nui.py
//      `run_widget`, `run_kv`), in the one Python the `KivyApp` launched,
//      beside every other view's;
//    - it draws in the process's one GL context (`KivyHost`), into its
//      window's framebuffer 0, at the view's size in pixels;
//    - it runs on a display-synced clock of its own (`DisplaySync`): each
//      tick is a pass of its loop, and a pass that draws presents, after
//      which the frame is written into the view's texture (`KivyFrames`);
//    - the view's input goes to the widget as SDL's events (KivyInput).
//
//  The widget belongs to the view's state: a view that leaves the tree
//  stops its clock, and back in the tree it ticks again; when the view's
//  state goes, so does its widget (its loop stopped, its window closed).
//

import CKivyNUI
@preconcurrency import CVulkan
import NucleantSync
import NucleantUI

/// A view showing a Kivy widget, with no Kivy App: an instance of a widget
/// class, or the root widget of kv language text.
///
/// ```swift
/// VStack {
///     Text("Tasks")
///     KivyWidgetView("taskwidgets.QuickAdd")
///         .frame(height: 64)
///     KivyWidgetView(kv: """
///         BoxLayout:
///             Button:
///                 text: 'Hello'
///         """)
/// }
/// ```
///
/// Each view shows a widget of its own, side by side with the others in
/// the same Python. It takes whatever space it is offered, so give it a
/// `.frame` where it has nothing to fill. Python is started by `KivyApp`
/// at launch.
@View
public struct KivyWidgetView {
    @State private var session: KivyWidgetSession
    @Environment(\.kivyLauncher) var launcher
    @Environment(\.scenePhase) var scenePhase

    /// An instance of the Kivy widget class `widget`, named by its import
    /// path: `"package.module.Class"`. The kv rules the class needs are
    /// the ones its module loads as it is imported (`Builder.load_file` or
    /// `Builder.load_string` at its top level), as for any widget library.
    public init(_ widget: String, _viewID: ViewID = #viewID) {
        self._viewID = _viewID
        self.session = KivyWidgetSession(name: widget) { launcher, window in
            try launcher.runWidget(widget, window: window)
        }
    }

    /// The root widget of `kv`, kv language text with a root rule (a
    /// widget class at no indentation), its rules loaded for this view
    /// alone.
    public init(kv: String, _viewID: ViewID = #viewID) {
        self._viewID = _viewID
        self.session = KivyWidgetSession(name: "kv") { launcher, window in
            try launcher.runKV(kv, window: window)
        }
    }

    public var body: some View {
        TextureView(source: session)
            .onAppear { session.launcher = launcher }
            .onChange(of: scenePhase, initial: true) { session.scenePhase = scenePhase }
    }
}

/// One `KivyWidgetView`'s widget: its window and its clock.
@MainActor
final class KivyWidgetSession: TextureSource {
    typealias Node = NucleantRenderNode

    /// What the view shows, for messages: the widget class's path, or kv.
    let name: String
    /// Shows the widget in the Kivy window at an address.
    private let show: (KivyLauncher, UInt) throws -> Void
    /// The widget's Python, from the view's environment.
    var launcher: KivyLauncher?
    /// Kivy's clock skips its ticks while the window is in the background:
    /// nothing may reach the GPU then.
    var scenePhase: ScenePhase = .active

    /// The view's texture, while the view shows its widget.
    private(set) var texture: ViewTexture<NucleantRenderNode>?
    /// The widget's clock, while the view shows it: its `DisplaySync`
    /// callback.
    private var clock: Int?
    var isTicking: Bool { clock != nil }

    /// The widget's window, from its start on.
    private(set) var window: KivyHostWindow?
    private var frames: KivyFrames?
    /// The view's input, for its widget.
    private(set) lazy var input = KivyInput { [weak self] event in self?.window?.push(event) }
    /// What the widget draws at: the texture's pixels, and its pixels per
    /// point.
    private(set) var pixelSize = (width: 0, height: 0)
    private(set) var scale: Double = 1

    init(name: String, show: @escaping (KivyLauncher, UInt) throws -> Void) {
        self.name = name
        self.show = show
    }

    /// The view's state is gone: so is its widget.
    isolated deinit {
        stopClock()
        guard let window else { return }
        do {
            try launcher?.closeApp(window: window.address)
        } catch {
            print("KivyWidgetView: closing \(name): \(error)")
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

    // MARK: - The widget's clock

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

    /// One tick of the widget's clock: show the widget the first time, then
    /// let its loop run a pass, which presents when it draws (`deliver`).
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

    /// The texture's size and scale, for the widget: a new image to present
    /// into at a new size, and Kivy told of it the way SDL would.
    private func follow(_ texture: ViewTexture<NucleantRenderNode>) {
        let size = (texture.pixelWidth, texture.pixelHeight)
        let scaleChanged = texture.scale != scale
        scale = texture.scale > 0 ? texture.scale : 1
        guard let window else {
            pixelSize = size
            return
        }
        if size != pixelSize {
            pixelSize = size
            do {
                let frames = try KivyFrames(device: window.host.device, width: size.0, height: size.1)
                self.frames = frames
                if let surface = window.surface { frames.takePresents(into: surface) }
            } catch {
                print("KivyWidgetView: \(name)'s image at \(size.0) x \(size.1) failed: \(error)")
            }
            window.resize(metrics())
        }
        if scaleChanged {
            try? launcher?.setDensity(scale)
        }
    }

    /// The process's host: the one registered, or, the first time, one
    /// registered here.
    private func host(_ launcher: KivyLauncher) throws -> KivyHost {
        if let host = KivyHost.current { return host }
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
        return host
    }

    private func start() {
        guard let launcher else { return }
        guard launcher.isLaunched else {
            print("KivyWidgetView: no Python; a KivyApp starts it at launch")
            stopClock()
            return
        }
        do {
            let host = try host(launcher)
            guard let window = host.openWindow(metrics: metrics()) else {
                print("KivyWidgetView: no window for \(name)")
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
            try show(launcher, window.address)
        } catch {
            print("KivyWidgetView: \(name): \(error)")
            stopClock()
        }
    }

    /// The widget presented, and its frame has finished: into the view's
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

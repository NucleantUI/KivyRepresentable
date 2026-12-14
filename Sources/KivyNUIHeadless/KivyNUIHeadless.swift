//
//  KivyNUIHeadless.swift
//  KivyNUIHeadless
//
//  A `KivyHost` on a device of its own, with no window, for a process
//  where Python is already running (tests): load this library, start the
//  host, then import Kivy and run apps in its windows (window_nui.py
//  `run_app`, or `WindowNUI(window=...)`). Frames are read back instead of
//  shown.
//

import CKivyNUI
import KivyRepresentable
import NucleantSkia
import NucleantUI
import Observation

nonisolated(unsafe) private var host: KivyHost?
/// Every window opened, the first one `kivy_nui_headless_start`'s.
nonisolated(unsafe) private var windows: [KivyHostWindow] = []

private func metrics(_ width: Int32, _ height: Int32, _ density: Float) -> KivyNUIWindowMetrics {
    KivyNUIWindowMetrics(
        width: width, height: height,
        pixel_width: Int32((Float(width) * density).rounded()),
        pixel_height: Int32((Float(height) * density).rounded()),
        density: density, dpi: 96 * density
    )
}

private func window(at address: UnsafeMutableRawPointer?) -> KivyHostWindow? {
    windows.first { $0.address == UInt(bitPattern: address) }
}

/// Registers a headless host with the shared library at `library_path`
/// (the libCKivyNUI Kivy's extensions link) and opens its first window,
/// `width` x `height` points at `density` pixels per point.
@_cdecl("kivy_nui_headless_start")
public func kivy_nui_headless_start(_ libraryPath: UnsafePointer<CChar>?, _ width: Int32, _ height: Int32, _ density: Float) -> Bool {
    do {
        let library = try KivyNUILibrary.load(path: libraryPath.map { String(cString: $0) })
        let started = KivyHost(library: library, device: try KivyGLDevice.headless())
        started.register()
        host = started
        return kivy_nui_headless_open_window(width, height, density) != nil
    } catch {
        print("kivy_nui_headless_start: \(error)")
        return false
    }
}

/// Another window, `width` x `height` points at `density` pixels per
/// point: its address, for Kivy. Nil before `kivy_nui_headless_start`.
@_cdecl("kivy_nui_headless_open_window")
public func kivy_nui_headless_open_window(_ width: Int32, _ height: Int32, _ density: Float) -> UnsafeMutableRawPointer? {
    guard let opened = host?.openWindow(metrics: metrics(width, height, density)) else { return nil }
    windows.append(opened)
    return UnsafeMutableRawPointer(bitPattern: opened.address)
}

/// The first window's address, for Kivy.
@_cdecl("kivy_nui_headless_window")
public func kivy_nui_headless_window() -> UnsafeMutableRawPointer? {
    windows.first.flatMap { UnsafeMutableRawPointer(bitPattern: $0.address) }
}

/// The first window's framebuffer 0 into `out` (pixel_width * pixel_height
/// * 4 bytes, RGBA, bottom row first). False before Kivy has its GL context.
@_cdecl("kivy_nui_headless_read")
public func kivy_nui_headless_read(_ out: UnsafeMutablePointer<UInt8>?) -> Bool {
    kivy_nui_headless_read_window(kivy_nui_headless_window(), out)
}

/// The framebuffer 0 of the window at `address` into `out`, as
/// `kivy_nui_headless_read`.
@_cdecl("kivy_nui_headless_read_window")
public func kivy_nui_headless_read_window(_ address: UnsafeMutableRawPointer?, _ out: UnsafeMutablePointer<UInt8>?) -> Bool {
    guard let out, let pixels = window(at: address)?.readFramebuffer() else { return false }
    out.update(from: pixels, count: pixels.count)
    return true
}

/// Skia draws a known picture into Kivy's texture `texture` (its `id`),
/// `width` x `height` pixels, in place: white, a red band over the top
/// quarter, a blue circle below the middle, and a line of text at the
/// bottom-left, all with the first row at the top. False when Kivy has no
/// GL context or Skia couldn't draw into the texture.
@_cdecl("kivy_nui_headless_skia_pattern")
public func kivy_nui_headless_skia_pattern(_ texture: UInt32, _ width: Int32, _ height: Int32) -> Bool {
    guard let gl = host?.gl else { return false }
    let w = Float(width), h = Float(height)
    do {
        try gl.drawWithSkia(texture: texture) { canvas in
            canvas.clear(SIMD4<Float>(1, 1, 1, 1))
            canvas.drawRect(x: 0, y: 0, w: w, h: h / 4, paint: SkPaint(color: SIMD4(1, 0, 0, 1)))
            canvas.drawCircle(cx: w / 2, cy: h * 0.625, radius: h / 6, paint: SkPaint(color: SIMD4(0, 0, 1, 1)))
            let font = SkFont(SkFontMgr.matchFamilyStyle(nil), size: 14)
            canvas.drawString("Skia", x: 4, y: h - 6, font: font, paint: SkPaint(color: SIMD4(0, 0, 0, 1)))
        }
        return true
    } catch {
        print("kivy_nui_headless_skia_pattern: \(error)")
        return false
    }
}

/// The model of the NucleantUI view `kivy_nui_headless_view_update` draws.
@Observable
final class HeadlessSwatch: @unchecked Sendable {
    var green = false
}

/// Half-transparent white over the top 20 points, blue below it, or green
/// once the model says so.
@View
struct HeadlessSwatchView {
    let swatch: HeadlessSwatch

    var body: some View {
        VStack(spacing: 0) {
            Color(red: 1, green: 1, blue: 1, opacity: 0.5)
                .frame(height: 20)
            Color(red: 0, green: swatch.green ? 1 : 0, blue: swatch.green ? 0 : 1)
        }
    }
}

private let swatch = HeadlessSwatch()
private let swatchView = ViewWidget(swatch) { HeadlessSwatchView(swatch: $0) }

/// The `ViewWidget` of `HeadlessSwatchView` drawn into Kivy's texture
/// `texture` at `scale` pixels per point, if it changed (`ViewWidget.update`,
/// what Kivy's `NUIView` calls on the view Python hands it).
@_cdecl("kivy_nui_headless_view_update")
public func kivy_nui_headless_view_update(_ texture: UInt32, _ scale: Double) -> Bool {
    swatchView.update(texture: Int(texture), scale: scale)
}

/// Turns the swatch's lower part green, or blue again.
@_cdecl("kivy_nui_headless_view_set_green")
public func kivy_nui_headless_view_set_green(_ green: Bool) {
    swatch.green = green
}

@_cdecl("kivy_nui_headless_stop")
public func kivy_nui_headless_stop() {
    for window in windows { window.close() }
    windows = []
    host?.unregister()
    host = nil
}

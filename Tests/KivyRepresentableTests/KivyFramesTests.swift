import Testing
import CKivyNUI
import CVulkan
@testable import KivyRepresentable

/// Kivy's present, into what a KivyAppView's texture is written from: the
/// whole frame, BGRA, row 0 on top — as `ViewTexture.write` takes it.
@MainActor
@Suite(.serialized)
struct KivyFramesTests {

    /// Framebuffer 0, 64 x 64: bottom half red, top half green, in GL's
    /// terms (row 0 at the bottom).
    private func drawHalves() throws -> KivyGL {
        let gl = try KivyGL(device: KivyGLTests.device(), width: 64, height: 64)
        KivyGL.current = gl
        let t = KivyGL.table.pointee
        t.glViewport!(0, 0, 64, 64)
        t.glClearColor!(0, 1, 0, 1)
        t.glClear!(GL.colorBufferBit)
        t.glEnable!(GL.scissorTest)
        t.glScissor!(0, 0, 64, 32)
        t.glClearColor!(1, 0, 0, 1)
        t.glClear!(GL.colorBufferBit)
        t.glDisable!(GL.scissorTest)
        return gl
    }

    private func pixel(_ pixels: [UInt8], width: Int, x: Int, y: Int) -> [UInt8] {
        let at = (y * width + x) * 4
        return Array(pixels[at..<at + 4])
    }

    private let greenBGRA: [UInt8] = [0, 255, 0, 255]
    private let redBGRA: [UInt8] = [0, 0, 255, 255]

    @Test func readbackFramesHoldThePresentRowZeroOnTopAsBGRA() throws {
        let gl = try drawHalves()
        let frames = try KivyReadbackFrames(device: KivyGLTests.device(), width: 64, height: 64)
        frames.takePresents(into: gl.surface)
        gl.present()
        let pixels = frames.pixels()
        #expect(pixels.count == 64 * 64 * 4)
        #expect(pixel(pixels, width: 64, x: 10, y: 10) == greenBGRA)
        #expect(pixel(pixels, width: 64, x: 10, y: 50) == redBGRA)
    }

    @Test func readbackFramesFollowEachPresent() throws {
        let gl = try drawHalves()
        let frames = try KivyReadbackFrames(device: KivyGLTests.device(), width: 64, height: 64)
        frames.takePresents(into: gl.surface)
        gl.present()
        _ = frames.pixels()
        let t = KivyGL.table.pointee
        t.glClearColor!(0, 0, 1, 1)
        t.glClear!(GL.colorBufferBit)
        gl.present()
        #expect(pixel(frames.pixels(), width: 64, x: 32, y: 32) == [255, 0, 0, 255])
    }

    #if os(macOS) || os(iOS)
    @Test func surfaceFramesHoldThePresentRowZeroOnTopAsBGRA() throws {
        let gl = try drawHalves()
        let frames = try KivySurfaceFrames(device: KivyGLTests.device(), width: 64, height: 64)
        frames.takePresents(into: gl.surface)
        gl.present()
        let pixels = frames.pixels()
        #expect(pixels.count == 64 * 64 * 4)
        #expect(pixel(pixels, width: 64, x: 10, y: 10) == greenBGRA)
        #expect(pixel(pixels, width: 64, x: 10, y: 50) == redBGRA)
    }

    @Test func surfaceFramesScaleAPresentOfAnotherSize() throws {
        // Framebuffer 0 at 64 x 64 into a 32 x 16 surface: the halves stay.
        let gl = try drawHalves()
        let frames = try KivySurfaceFrames(device: KivyGLTests.device(), width: 32, height: 16)
        frames.takePresents(into: gl.surface)
        gl.present()
        let pixels = frames.pixels()
        #expect(pixel(pixels, width: 32, x: 16, y: 2) == greenBGRA)
        #expect(pixel(pixels, width: 32, x: 16, y: 13) == redBGRA)
    }
    #endif
}

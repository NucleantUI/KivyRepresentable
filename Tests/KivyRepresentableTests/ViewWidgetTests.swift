import Foundation
import Testing
import CKivyNUI
import NucleantUI
import Observation
@testable import KivyRepresentable

@Observable
final class SwatchModel: @unchecked Sendable {
    var top = Color(red: 1, green: 0, blue: 0)
}

/// 8 points of the model's color, 8 of half-transparent white, then blue.
@View
struct SwatchView {
    let model: SwatchModel

    var body: some View {
        VStack(spacing: 0) {
            model.top
                .frame(height: 8)
            Color(red: 1, green: 1, blue: 1, opacity: 0.5)
                .frame(height: 8)
            Color(red: 0, green: 0, blue: 1)
        }
    }
}

/// Kivy's GL on a headless device, called as Kivy calls it: textures, and
/// their pixels read back through a framebuffer, first row first.
@MainActor
private struct TextureClient {
    let gl: KivyGL
    let t: KivyNUIGL

    init() throws {
        gl = try KivyGL(device: ViewWidgetTests.device(), width: 64, height: 64)
        KivyGL.current = gl
        t = KivyGL.table.pointee
    }

    /// A transparent texture, as Kivy's `Texture.create` + `bind()` leaves it.
    func texture(width: Int, height: Int) -> GLuint {
        var name: GLuint = 0
        t.glGenTextures!(1, &name)
        t.glBindTexture!(GL.texture2D, name)
        let zeros = [UInt8](repeating: 0, count: width * height * 4)
        t.glTexImage2D!(GL.texture2D, 0, GLint(GL.rgba), GLsizei(width), GLsizei(height), 0, GL.rgba, GL.unsignedByte, zeros)
        return name
    }

    func pixels(of texture: GLuint, width: Int, height: Int) -> [SIMD4<UInt8>] {
        var framebuffer: GLuint = 0
        t.glGenFramebuffers!(1, &framebuffer)
        t.glBindFramebuffer!(GL.framebuffer, framebuffer)
        t.glFramebufferTexture2D!(GL.framebuffer, GL.colorAttachment0, GL.texture2D, texture, 0)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        t.glReadPixels!(0, 0, GLsizei(width), GLsizei(height), GL.rgba, GL.unsignedByte, &bytes)
        t.glBindFramebuffer!(GL.framebuffer, 0)
        t.glDeleteFramebuffers!(1, &framebuffer)
        return stride(from: 0, to: bytes.count, by: 4).map {
            SIMD4(bytes[$0], bytes[$0 + 1], bytes[$0 + 2], bytes[$0 + 3])
        }
    }
}

private func near(_ a: SIMD4<UInt8>, _ b: SIMD4<UInt8>, _ tolerance: Int = 2) -> Bool {
    (0..<4).allSatisfy { abs(Int(a[$0]) - Int(b[$0])) <= tolerance }
}

private let red = SIMD4<UInt8>(255, 0, 0, 255)
private let green = SIMD4<UInt8>(0, 255, 0, 255)
private let blue = SIMD4<UInt8>(0, 0, 255, 255)
/// Half-transparent white, premultiplied as Skia draws it.
private let halfWhite = SIMD4<UInt8>(128, 128, 128, 128)

@MainActor
@Suite(.serialized)
struct ViewWidgetTests {

    nonisolated(unsafe) static var shared: KivyGLDevice?

    static func device() throws -> KivyGLDevice {
        if let shared { return shared }
        let device = try KivyGLDevice.headless()
        shared = device
        return device
    }

    /// The view is laid out at the texture's size in points and drawn into
    /// its image: its top is the texture's first row, as Kivy's image data.
    @Test func drawsTheViewIntoAKivyTexture() throws {
        let client = try TextureClient()
        let texture = client.texture(width: 64, height: 64)
        let widget = ViewWidget(SwatchModel()) { SwatchView(model: $0) }

        #expect(widget.update(texture: Int(texture), scale: 2))
        let pixels = client.pixels(of: texture, width: 64, height: 64)
        // 2 pixels a point: 16 rows of red, 16 of half white, then blue.
        #expect(pixels[8 * 64 + 32] == red)
        #expect(near(pixels[24 * 64 + 32], halfWhite), "\(pixels[24 * 64 + 32])")
        #expect(pixels[48 * 64 + 32] == blue)
    }

    /// Nothing changed, nothing drawn; a change to what the view read on
    /// its model draws it again, on the same texture.
    @Test func drawsAgainOnlyWhenTheModelChanges() throws {
        let client = try TextureClient()
        let texture = client.texture(width: 64, height: 64)
        let model = SwatchModel()
        let widget = ViewWidget(model) { SwatchView(model: $0) }

        #expect(widget.update(texture: Int(texture), scale: 2))
        #expect(!widget.update(texture: Int(texture), scale: 2))

        model.top = Color(red: 0, green: 1, blue: 0)
        #expect(widget.update(texture: Int(texture), scale: 2))
        #expect(!widget.update(texture: Int(texture), scale: 2))
        let pixels = client.pixels(of: texture, width: 64, height: 64)
        #expect(pixels[8 * 64 + 32] == green)
        #expect(pixels[48 * 64 + 32] == blue)
    }

    /// Another texture (Kivy's after a resize) is drawn whole, at its own
    /// size and scale, though the model is as it was.
    @Test func drawsANewTextureWhole() throws {
        let client = try TextureClient()
        let model = SwatchModel()
        let widget = ViewWidget(model) { SwatchView(model: $0) }
        let first = client.texture(width: 64, height: 64)
        #expect(widget.update(texture: Int(first), scale: 2))

        let second = client.texture(width: 32, height: 48)
        #expect(widget.update(texture: Int(second), scale: 1))
        let pixels = client.pixels(of: second, width: 32, height: 48)
        // 1 pixel a point: 8 rows of red, 8 of half white, then blue.
        #expect(pixels[4 * 32 + 16] == red)
        #expect(near(pixels[12 * 32 + 16], halfWhite), "\(pixels[12 * 32 + 16])")
        #expect(pixels[40 * 32 + 16] == blue)
    }

    /// A name with no texture, or no image yet, draws nothing.
    @Test func drawsNothingWithoutATexture() throws {
        let client = try TextureClient()
        let widget = ViewWidget(SwatchModel()) { SwatchView(model: $0) }
        #expect(!widget.update(texture: 999, scale: 1))
        var empty: GLuint = 0
        client.t.glGenTextures!(1, &empty)
        #expect(!widget.update(texture: Int(empty), scale: 1))
    }
}

import Foundation
import NucleantUI
import KivyRepresentable
@preconcurrency import PySwiftKit
import PySwiftWrapper

@PyClass(swift_mode: .v6)
final class PyOpenWindow: @unchecked Sendable, PyClassProtocol {
    
    static let shared = PyOpenWindow()

    var winAction: OpenWindowAction? // set by the

    @PyMethod
    @MainActor
    static func open(_id: String) {
        //MainActor.assumeIsolated {
            shared.winAction?(id: _id)
        //}
    }
        

}
@MainActor
@Observable
@PyClass(swift_mode: .v6)
final class NucleantKivyWidget {
    
    private var tex: RenderTexture
    
    @PyProperty()
    var currentColor: Color = .blue
    
    
    @PyInit
    init(size: Size) {
        tex = renderTexture(size: size) { [weak self] in
            if let self {
                
            }
        }
        
        // connect RenderTexture to kivy Texture
        // soo both shares same VkImage, and renders into that, then later
        // kivy projects the texture to the view
    }
    
    @PyMethod
    func render(size: Size) {
        let tex = renderTexture(size: size) {
            
        }
        
        
    }
    
}

@PyModule
struct WindowHandler: PyModuleProtocol {
    
    static var py_classes: [any (PyClassProtocol & AnyObject).Type] { [
        PyOpenWindow.self
    ] }
}

/// Runs `playground`, or the module named on the command line
/// (`PlaygroundApp showcase`).
@main
struct PlaygroundApp: KivyApp {
    /// Installed by ../build.sh, bundled as the target's resource.
    ///
    
    var site_packages: String {
        Bundle.module.resourceURL!.appendingPathComponent("site_packages").path
    }
    
    var pySwiftImports: [PySwiftModuleImport] = [
        .init(name: WindowHandler.py_name, module: WindowHandler.py_init)
    ]

    var body: some Scene {
        KivyWindowGroup("Kivy Playground", module: CommandLine.arguments.dropFirst().first ?? "playground")
    }
}

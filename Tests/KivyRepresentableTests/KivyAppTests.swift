import Testing
import NucleantUI
@testable import KivyRepresentable

struct DemoKivyApp: KivyApp {
    var site_packages: String { "/app/site_packages" }

    var body: some Scene {
        WindowGroup("Kivy") { EmptyView() }
    }
}

struct DemoNucleantApp: NucleantApp {
    var body: some Scene {
        WindowGroup("Nucleant") { EmptyView() }
    }
}

@MainActor
struct KivyAppTests {
    /// A KivyAppView is a TextureView, which NucleantUI's own node places.
    @Test func kivyAppRendersWithNucleantRenderNode() {
        #expect(DemoKivyApp.RenderNode.self == NucleantRenderNode.self)
    }

    @Test func nucleantAppKeepsNucleantRenderNode() {
        #expect(DemoNucleantApp.RenderNode.self == NucleantRenderNode.self)
    }

    @Test func aKivyAppsWindowsAreOrdinaryWindows() {
        let windows: [HostingWindow<DemoKivyApp.RenderNode>] = DemoKivyApp().body._makeWindows()
        #expect(windows.count == 1)
    }

    @Test func aKivyWindowGroupIsOneWindow() {
        let windows: [HostingWindow<NucleantRenderNode>] = KivyWindowGroup("One", module: "one")._makeWindows()
        #expect(windows.count == 1)
    }

    @Test func noPythonOutsideAKivyApp() {
        // Only `KivyApp.main` launches Python; tests never run it.
        #expect(EnvironmentValues().kivyLauncher.isLaunched == false)
    }

    @Test func launcherKeepsTheSitePackagesItIsGiven() {
        let launcher = KivyLauncher(sitePackages: ["/app/site_packages"], home: "/python")
        #expect(launcher.sitePackages == ["/app/site_packages"])
        #expect(launcher.home == "/python")
        #expect(launcher.isLaunched == false)
    }
}

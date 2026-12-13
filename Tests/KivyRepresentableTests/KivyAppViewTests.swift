import Testing
import CKivyNUI
import NucleantUI
@testable import KivyRepresentable

struct DemoKivyViewApp: KivyApp {
    var site_packages: String { "/app/site_packages" }

    var body: some Scene {
        WindowGroup("Kivy in a view") {
            ZStack {
                HStack {
                    Text("Beside Kivy")
                    KivyAppView(module: "playground")
                }
                Text("Over Kivy")
            }
        }
    }
}

struct TwoKivyAppsApp: KivyApp {
    var site_packages: String { "/app/site_packages" }

    var body: some Scene {
        WindowGroup("Two Kivy apps") {
            HStack {
                KivyAppView(module: "playground")
                KivyAppView(module: "playground")
            }
        }
    }
}

@MainActor
@Suite(.serialized)
struct KivyAppViewTests {

    @Test func aKivyAppViewGoesInAnOrdinaryWindowGroup() {
        let windows: [HostingWindow<DemoKivyViewApp.RenderNode>] = DemoKivyViewApp().body._makeWindows()
        #expect(windows.count == 1)
        #expect(DemoKivyViewApp.RenderNode.self == NucleantRenderNode.self)
    }

    @Test func severalKivyAppViewsGoInOneWindow() {
        let windows: [HostingWindow<TwoKivyAppsApp.RenderNode>] = TwoKivyAppsApp().body._makeWindows()
        #expect(windows.count == 1)
    }

    @Test func everyViewRunsAnAppOfItsOwn() {
        let first = KivyAppSession(module: "playground")
        let again = KivyAppSession(module: "playground")
        #expect(first !== again)
        #expect(first.module == "playground" && again.module == "playground")
        // No window until each starts its own.
        #expect(first.window == nil && again.window == nil)
    }

    @Test func noTextureNoClock() {
        let session = KivyAppSession(module: "playground")
        #expect(session.texture == nil)
        #expect(!session.isTicking)
    }

    @Test func kivyTakesTheRightButtonForItself() {
        let session = KivyAppSession(module: "playground")
        #expect(session.textureSecondaryDown(at: Point(x: 5, y: 5)))
        session.textureSecondaryUp(at: Point(x: 5, y: 5))
    }

    @Test func inputBeforeKivyStartsGoesNowhere() {
        // No host yet: nothing to queue into, and nothing breaks.
        let session = KivyAppSession(module: "playground")
        session.textureInput(.pointerDown(Point(x: 1, y: 1)))
        session.textureInput(.keyDown(keyCode: 0, characters: "a", modifiers: []))
        #expect(!session.isTicking)
    }
}

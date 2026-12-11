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

@MainActor
@Suite(.serialized)
struct KivyAppViewTests {

    init() {
        KivyAppSession.current = nil
    }

    @Test func aKivyAppViewGoesInAnOrdinaryWindowGroup() {
        let windows: [HostingWindow<DemoKivyViewApp.RenderNode>] = DemoKivyViewApp().body._makeWindows()
        #expect(windows.count == 1)
        #expect(DemoKivyViewApp.RenderNode.self == NucleantRenderNode.self)
    }

    @Test func everyViewShowsTheOneKivyRunning() {
        let first = KivyAppSession.running(module: "playground")
        let again = KivyAppSession.running(module: "playground")
        let other = KivyAppSession.running(module: "showcase")
        #expect(first === again && first === other)
        #expect(first.module == "playground")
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

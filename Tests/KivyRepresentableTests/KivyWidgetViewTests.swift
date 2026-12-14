import Testing
import CKivyNUI
import NucleantUI
@testable import KivyRepresentable

struct KivyWidgetsApp: KivyApp {
    var site_packages: String { "/app/site_packages" }

    var body: some Scene {
        WindowGroup("Kivy widgets") {
            VStack {
                Text("Beside Kivy")
                KivyWidgetView("taskwidgets.QuickAdd")
                    .frame(height: 64)
                KivyWidgetView(kv: """
                    BoxLayout:
                        Button:
                            text: 'Hello'
                    """)
            }
        }
    }
}

struct WidgetsAndAppApp: KivyApp {
    var site_packages: String { "/app/site_packages" }

    var body: some Scene {
        WindowGroup("Widgets and an app") {
            HStack {
                KivyAppView(module: "playground")
                KivyWidgetView("taskwidgets.QuickAdd")
            }
        }
    }
}

@MainActor
@Suite(.serialized)
struct KivyWidgetViewTests {

    @Test func kivyWidgetViewsGoInAnOrdinaryWindowGroup() {
        let windows: [HostingWindow<KivyWidgetsApp.RenderNode>] = KivyWidgetsApp().body._makeWindows()
        #expect(windows.count == 1)
        #expect(KivyWidgetsApp.RenderNode.self == NucleantRenderNode.self)
    }

    @Test func widgetsAndAppsGoInOneWindow() {
        let windows: [HostingWindow<WidgetsAndAppApp.RenderNode>] = WidgetsAndAppApp().body._makeWindows()
        #expect(windows.count == 1)
    }

    @Test func everyViewShowsAWidgetOfItsOwn() {
        var shown: [String] = []
        let first = KivyWidgetSession(name: "taskwidgets.QuickAdd") { _, _ in shown.append("first") }
        let again = KivyWidgetSession(name: "taskwidgets.QuickAdd") { _, _ in shown.append("again") }
        #expect(first !== again)
        #expect(first.name == "taskwidgets.QuickAdd" && again.name == "taskwidgets.QuickAdd")
        // No window, and nothing shown, until each starts its own.
        #expect(first.window == nil && again.window == nil)
        #expect(shown.isEmpty)
    }

    @Test func noTextureNoClock() {
        let session = KivyWidgetSession(name: "kv") { _, _ in }
        #expect(session.texture == nil)
        #expect(!session.isTicking)
    }

    @Test func kivyTakesTheRightButtonForItself() {
        let session = KivyWidgetSession(name: "kv") { _, _ in }
        #expect(session.textureSecondaryDown(at: Point(x: 5, y: 5)))
        session.textureSecondaryUp(at: Point(x: 5, y: 5))
    }

    @Test func inputBeforeKivyStartsGoesNowhere() {
        let session = KivyWidgetSession(name: "kv") { _, _ in }
        session.textureInput(.pointerDown(Point(x: 1, y: 1)))
        session.textureInput(.keyDown(keyCode: 0, characters: "a", modifiers: []))
        #expect(!session.isTicking)
    }
}

import Testing
import CKivyNUI

/// What a window's host callbacks saw, reached through the table's `context`.
final class HostLog {
    var presents = 0
    var titles: [String] = []
    var closes = 0
    var liveContexts = 0
}

/// What Kivy's tick saw.
final class KivyLog {
    var ticks: [Double] = []
}

/// A window with no host callbacks, closed after `body`.
private func withWindow<T>(_ host: KivyNUIWindowHost = KivyNUIWindowHost(), _ body: (OpaquePointer) throws -> T) rethrows -> T {
    var host = host
    let window = kivy_nui_open_window(&host)!
    defer { kivy_nui_close_window(window) }
    return try body(window)
}

private func motion(_ x: Int32, _ y: Int32 = 0) -> KivyNUIEvent {
    var event = KivyNUIEvent()
    event.type = KIVY_NUI_EVENT_MOUSE_MOTION
    event.mouse = KivyNUIMouseEvent(x: x, y: y, button: 0)
    return event
}

/// The library holds the host process-wide, so these run one at a time.
@Suite(.serialized)
struct KivyNUITests {

    @Test func noHostMeansNoGLAndNoCrash() {
        kivy_nui_set_host(nil)
        #expect(!kivy_nui_is_hosted())
        #expect(kivy_nui_gl() == nil)
        // No window at all: every call is a no-op.
        kivy_nui_present(nil)
        kivy_nui_set_title(nil, "ignored")
        var metrics = KivyNUIWindowMetrics(width: 9, height: 9, pixel_width: 9, pixel_height: 9, density: 9, dpi: 9)
        kivy_nui_get_window_metrics(nil, &metrics)
        #expect(metrics.width == 0 && metrics.pixel_height == 0)
        var event = motion(1)
        kivy_nui_push_event(nil, &event)
        #expect(!kivy_nui_poll_event(nil, &event))
        kivy_nui_tick(nil, 1)
    }

    @Test func glContextRequestsReachTheWindowsHost() {
        // A window whose host makes no context: Kivy's window has to fail,
        // not draw nowhere.
        withWindow { window in
            #expect(!kivy_nui_create_gl_context(window))
            kivy_nui_destroy_gl_context(window)
        }

        let log = HostLog()
        let context = Unmanaged.passRetained(log)
        defer { context.release() }
        var host = KivyNUIWindowHost()
        host.context = context.toOpaque()
        host.create_gl_context = { context in
            Unmanaged<HostLog>.fromOpaque(context!).takeUnretainedValue().liveContexts += 1
            return true
        }
        host.destroy_gl_context = { context in
            Unmanaged<HostLog>.fromOpaque(context!).takeUnretainedValue().liveContexts -= 1
        }
        withWindow(host) { window in
            #expect(kivy_nui_create_gl_context(window))
            #expect(log.liveContexts == 1)
            kivy_nui_destroy_gl_context(window)
            #expect(log.liveContexts == 0)
        }
    }

    @Test func hostTablesAreForwardedWithContext() {
        var gl = KivyNUIGL()
        gl.glClear = { _ in }
        withUnsafePointer(to: &gl) { glPointer in
            var host = KivyNUIHost()
            host.gl = glPointer
            kivy_nui_set_host(&host)
            defer { kivy_nui_set_host(nil) }
            #expect(kivy_nui_is_hosted())
            #expect(kivy_nui_gl() == glPointer)
            #expect(kivy_nui_gl()!.pointee.glClear != nil)
            #expect(kivy_nui_gl()!.pointee.glDrawArrays == nil)
        }

        let log = HostLog()
        let context = Unmanaged.passRetained(log)
        defer { context.release() }
        var host = KivyNUIWindowHost()
        host.context = context.toOpaque()
        host.present = { context in
            Unmanaged<HostLog>.fromOpaque(context!).takeUnretainedValue().presents += 1
        }
        host.set_title = { context, utf8 in
            Unmanaged<HostLog>.fromOpaque(context!).takeUnretainedValue().titles.append(String(cString: utf8!))
        }
        host.request_close = { context in
            Unmanaged<HostLog>.fromOpaque(context!).takeUnretainedValue().closes += 1
        }
        host.get_window_metrics = { _, out in
            out!.pointee = KivyNUIWindowMetrics(width: 800, height: 600, pixel_width: 1600, pixel_height: 1200, density: 2, dpi: 192)
        }
        withWindow(host) { window in
            kivy_nui_present(window)
            kivy_nui_present(window)
            kivy_nui_set_title(window, "Kivy")
            kivy_nui_request_close(window)
            // Not provided by this host: must be a no-op.
            kivy_nui_show_keyboard(window)

            var metrics = KivyNUIWindowMetrics()
            kivy_nui_get_window_metrics(window, &metrics)
            #expect(metrics.width == 800 && metrics.pixel_width == 1600 && metrics.density == 2)
        }
        #expect(log.presents == 2)
        #expect(log.titles == ["Kivy"])
        #expect(log.closes == 1)
    }

    @Test func tickReachesKivyOnlyWhileRegistered() {
        let log = KivyLog()
        let context = Unmanaged.passRetained(log)
        defer { context.release() }

        withWindow { window in
            kivy_nui_tick(window, 1)
            var kivy = KivyNUIKivy()
            kivy.context = context.toOpaque()
            kivy.tick = { context, dt in
                Unmanaged<KivyLog>.fromOpaque(context!).takeUnretainedValue().ticks.append(dt)
            }
            kivy_nui_set_kivy(window, &kivy)
            kivy_nui_tick(window, 0.016)
            kivy_nui_tick(window, 0.017)
            kivy_nui_set_kivy(window, nil)
            kivy_nui_tick(window, 2)
        }
        #expect(log.ticks == [0.016, 0.017])
    }

    @Test func eachWindowHasItsOwnQueueAndTick() {
        let first = KivyLog(), second = KivyLog()
        let firstContext = Unmanaged.passRetained(first), secondContext = Unmanaged.passRetained(second)
        defer {
            firstContext.release()
            secondContext.release()
        }
        let tick: @convention(c) (UnsafeMutableRawPointer?, Double) -> Void = { context, dt in
            Unmanaged<KivyLog>.fromOpaque(context!).takeUnretainedValue().ticks.append(dt)
        }
        withWindow { a in
            withWindow { b in
                var kivyA = KivyNUIKivy(context: firstContext.toOpaque(), tick: tick)
                var kivyB = KivyNUIKivy(context: secondContext.toOpaque(), tick: tick)
                kivy_nui_set_kivy(a, &kivyA)
                kivy_nui_set_kivy(b, &kivyB)

                var event = motion(1)
                kivy_nui_push_event(a, &event)
                event = motion(2)
                kivy_nui_push_event(b, &event)
                event = motion(3)
                kivy_nui_push_event(a, &event)

                var out = KivyNUIEvent()
                #expect(kivy_nui_poll_event(b, &out) && out.mouse.x == 2)
                #expect(!kivy_nui_poll_event(b, &out))
                #expect(kivy_nui_poll_event(a, &out) && out.mouse.x == 1)
                #expect(kivy_nui_poll_event(a, &out) && out.mouse.x == 3)
                #expect(!kivy_nui_poll_event(a, &out))

                kivy_nui_tick(a, 1)
                kivy_nui_tick(b, 2)
                kivy_nui_tick(a, 3)
            }
        }
        #expect(first.ticks == [1, 3])
        #expect(second.ticks == [2])
    }

    @Test func aWindowIsMadeCurrentBeforeEachOfItsTicks() {
        /// Who was current, and what the ticks saw of it.
        final class Order {
            var current = ""
            var seen: [String] = []
        }
        let order = Order()
        let context = Unmanaged.passRetained(order)
        defer { context.release() }
        var a = KivyNUIWindowHost(), b = KivyNUIWindowHost()
        a.context = context.toOpaque()
        b.context = context.toOpaque()
        a.make_current = { Unmanaged<Order>.fromOpaque($0!).takeUnretainedValue().current = "a" }
        b.make_current = { Unmanaged<Order>.fromOpaque($0!).takeUnretainedValue().current = "b" }
        let tick: @convention(c) (UnsafeMutableRawPointer?, Double) -> Void = { context, _ in
            let order = Unmanaged<Order>.fromOpaque(context!).takeUnretainedValue()
            order.seen.append(order.current)
        }
        withWindow(a) { windowA in
            withWindow(b) { windowB in
                var kivy = KivyNUIKivy(context: context.toOpaque(), tick: tick)
                kivy_nui_set_kivy(windowA, &kivy)
                kivy_nui_set_kivy(windowB, &kivy)
                kivy_nui_tick(windowA, 0)
                kivy_nui_tick(windowB, 0)
                kivy_nui_tick(windowA, 0)
                // No Kivy, no tick: nothing to make current for.
                kivy_nui_set_kivy(windowB, nil)
                kivy_nui_tick(windowB, 0)
            }
        }
        #expect(order.seen == ["a", "b", "a"])
        #expect(order.current == "a")
    }

    @Test func aWindowKivyHoldsOutlivesTheHostsClose() {
        let log = HostLog()
        let context = Unmanaged.passRetained(log)
        defer { context.release() }
        var host = KivyNUIWindowHost()
        host.context = context.toOpaque()
        host.present = { context in
            Unmanaged<HostLog>.fromOpaque(context!).takeUnretainedValue().presents += 1
        }
        let window = kivy_nui_open_window(&host)!
        kivy_nui_retain_window(window)
        kivy_nui_present(window)
        var event = motion(1)
        kivy_nui_push_event(window, &event)

        kivy_nui_close_window(window)
        // Closed: Kivy's calls reach no host, and nothing is queued for it.
        kivy_nui_present(window)
        #expect(!kivy_nui_poll_event(window, &event))
        kivy_nui_push_event(window, &event)
        #expect(!kivy_nui_poll_event(window, &event))
        var metrics = KivyNUIWindowMetrics(width: 9, height: 9, pixel_width: 9, pixel_height: 9, density: 9, dpi: 9)
        kivy_nui_get_window_metrics(window, &metrics)
        #expect(metrics.width == 0)
        // Closing twice is the host's one close.
        kivy_nui_close_window(window)
        kivy_nui_present(window)
        kivy_nui_release_window(window)
        #expect(log.presents == 1)
    }

    @Test func eventsComeOutInOrderPastTheInitialCapacity() {
        withWindow { window in
            for i in 0..<200 {
                var event = motion(Int32(i), Int32(-i))
                kivy_nui_push_event(window, &event)
            }
            var event = KivyNUIEvent()
            for i in 0..<200 {
                #expect(kivy_nui_poll_event(window, &event))
                #expect(event.type == KIVY_NUI_EVENT_MOUSE_MOTION)
                #expect(event.mouse.x == Int32(i) && event.mouse.y == Int32(-i))
            }
            #expect(!kivy_nui_poll_event(window, &event))
        }
    }

    @Test func noneEventsAreDropped() {
        withWindow { window in
            var event = KivyNUIEvent()
            kivy_nui_push_event(window, &event)
            #expect(!kivy_nui_poll_event(window, &event))
        }
    }

    @Test func dropTextIsCopiedAndLivesUntilTheNextPoll() {
        withWindow { window in
            var path = Array("/tmp/a.png".utf8CString)
            path.withUnsafeMutableBufferPointer { buffer in
                var event = KivyNUIEvent()
                event.type = KIVY_NUI_EVENT_DROP_FILE
                event.drop = KivyNUIDropEvent(utf8: buffer.baseAddress, x: 0, y: 0)
                kivy_nui_push_event(window, &event)
                // The caller's buffer can change right after the push.
                buffer[1] = CChar(UInt8(ascii: "X"))
            }
            var event = KivyNUIEvent()
            #expect(kivy_nui_poll_event(window, &event))
            #expect(event.type == KIVY_NUI_EVENT_DROP_FILE)
            #expect(String(cString: event.drop.utf8) == "/tmp/a.png")
            #expect(!kivy_nui_poll_event(window, &event))
        }
    }

    @Test func dropTextStillQueuedIsFreedWithTheWindow() {
        // Leaks or double frees show under the address sanitizer; here it
        // has to not crash.
        withWindow { window in
            var path = Array("/tmp/b.png".utf8CString)
            path.withUnsafeMutableBufferPointer { buffer in
                var event = KivyNUIEvent()
                event.type = KIVY_NUI_EVENT_DROP_TEXT
                event.drop = KivyNUIDropEvent(utf8: buffer.baseAddress, x: 0, y: 0)
                kivy_nui_push_event(window, &event)
                kivy_nui_push_event(window, &event)
            }
            var event = KivyNUIEvent()
            #expect(kivy_nui_poll_event(window, &event))
        }
    }

    @Test func textIsAlwaysTerminated() {
        withWindow { window in
            var event = KivyNUIEvent()
            event.type = KIVY_NUI_EVENT_TEXT_INPUT
            withUnsafeMutableBytes(of: &event.text.utf8) { bytes in
                for i in bytes.indices { bytes[i] = UInt8(ascii: "a") }
            }
            kivy_nui_push_event(window, &event)
            var out = KivyNUIEvent()
            #expect(kivy_nui_poll_event(window, &out))
            let text = withUnsafeBytes(of: out.text.utf8) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            #expect(text == String(repeating: "a", count: Int(KIVY_NUI_TEXT_SIZE) - 1))
        }
    }
}

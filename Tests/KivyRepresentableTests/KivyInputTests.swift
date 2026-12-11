import Testing
import CKivyNUI
import NucleantUI
@testable import KivyRepresentable

/// One event as Kivy's nui window reads it.
enum InputEvent: Equatable {
    case motion(Int32, Int32)
    case buttonDown(Int32, Int32, UInt8)
    case buttonUp(Int32, Int32, UInt8)
    case wheel(Int32, Int32, at: Int32, Int32)
    case leave
    case keyDown(Int32, mod: UInt16)
    case keyUp(Int32, mod: UInt16)
    case text
}

@MainActor
final class InputEvents {
    var events: [InputEvent] = []

    lazy var input = KivyInput { [unowned self] event in
        switch event.type {
        case KIVY_NUI_EVENT_MOUSE_MOTION: events.append(.motion(event.mouse.x, event.mouse.y))
        case KIVY_NUI_EVENT_MOUSE_BUTTON_DOWN: events.append(.buttonDown(event.mouse.x, event.mouse.y, event.mouse.button))
        case KIVY_NUI_EVENT_MOUSE_BUTTON_UP: events.append(.buttonUp(event.mouse.x, event.mouse.y, event.mouse.button))
        case KIVY_NUI_EVENT_MOUSE_WHEEL:
            events.append(.wheel(event.wheel.x, event.wheel.y, at: event.wheel.mouse_x, event.wheel.mouse_y))
        case KIVY_NUI_EVENT_WINDOW_LEAVE: events.append(.leave)
        case KIVY_NUI_EVENT_KEY_DOWN: events.append(.keyDown(event.key.keycode, mod: event.key.mod))
        case KIVY_NUI_EVENT_KEY_UP: events.append(.keyUp(event.key.keycode, mod: event.key.mod))
        case KIVY_NUI_EVENT_TEXT_INPUT: events.append(.text)
        default: break
        }
    }

    func take() -> [InputEvent] {
        defer { events = [] }
        return events
    }
}

@MainActor
struct KivyInputTests {

    @Test func aPressIsSDLsFirstButtonInTheViewsOwnPoints() {
        let sent = InputEvents()
        sent.input.handle(.pointerDown(Point(x: 10.4, y: 20.6)))
        #expect(sent.take() == [.motion(10, 21), .buttonDown(10, 21, 1)])
    }

    @Test func dragsAndTheReleaseFollowThePressWhereverTheyGo() {
        let sent = InputEvents()
        sent.input.handle(.pointerDown(Point(x: 10, y: 10)))
        _ = sent.take()
        sent.input.handle(.pointerDragged(Point(x: 300, y: -5)))
        sent.input.handle(.pointerUp(Point(x: 300, y: -5), inside: false))
        #expect(sent.take() == [.motion(300, -5), .buttonUp(300, -5, 1)])
    }

    @Test func theRightButtonIsSDLsThird() {
        let sent = InputEvents()
        sent.input.secondaryDown(at: Point(x: 10, y: 10))
        sent.input.secondaryUp(at: Point(x: 12, y: 10))
        #expect(sent.take() == [.motion(10, 10), .buttonDown(10, 10, 3), .buttonUp(12, 10, 3)])
    }

    @Test func hoverIsKivysMotionAndLeavingTheViewItsWindowLeave() {
        let sent = InputEvents()
        sent.input.handle(.pointerMoved(Point(x: 20, y: 20)))
        sent.input.handle(.pointerExited)
        #expect(sent.take() == [.motion(20, 20), .leave])
    }

    @Test func theWheelIsOneSDLStepOnTheAxisMovedMoreWhereThePointerIs() {
        let sent = InputEvents()
        sent.input.handle(.pointerMoved(Point(x: 50, y: 50)))
        _ = sent.take()
        sent.input.handle(.scroll(dx: 0.5, dy: 7))
        sent.input.handle(.scroll(dx: 0, dy: -0.25))
        sent.input.handle(.scroll(dx: 3, dy: 1))
        sent.input.handle(.scroll(dx: 0, dy: 0))
        #expect(sent.take() == [.wheel(0, 1, at: 50, 50), .wheel(0, -1, at: 50, 50), .wheel(-1, 0, at: 50, 50)])
    }

    @Test func keysAreSDLsKeysAndText() {
        let sent = InputEvents()
        sent.input.handle(.keyDown(keyCode: 0x00, characters: "a", modifiers: []))
        sent.input.handle(.keyUp(keyCode: 0x00, characters: "a", modifiers: []))
        #expect(sent.take() == [.keyDown(97, mod: 0), .text, .keyUp(97, mod: 0)])
    }

    @Test func focusAloneSendsNothing() {
        let sent = InputEvents()
        sent.input.handle(.focusChanged(true))
        sent.input.handle(.focusChanged(false))
        #expect(sent.take() == [])
    }

    @Test func editCommandsAreTheShortcutsTheyStandFor() {
        let sent = InputEvents()
        let command = sent.input.keyboard.mod(for: [.command])
        let commandShift = sent.input.keyboard.mod(for: [.command, .shift])
        sent.input.handle(.edit(.copy))
        sent.input.handle(.edit(.paste))
        sent.input.handle(.edit(.redo))
        #expect(sent.take() == [
            .keyDown(99, mod: command), .keyUp(99, mod: command),
            .keyDown(118, mod: command), .keyUp(118, mod: command),
            .keyDown(122, mod: commandShift), .keyUp(122, mod: commandShift),
        ])
    }
}

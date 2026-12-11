//
//  KivyInput.swift
//  KivyRepresentable
//
//  A `KivyAppView`'s input for Kivy, as SDL reported it. The view is a
//  `TextureView`, so what reaches here is already the view's: a press on it
//  and the drags and release that follow, wherever they go; the mouse over
//  it; the wheel over it; the keys while it has them (it gets them by being
//  pressed). Positions are the view's own points, from its top-left — Kivy's.
//
//    - the left button is SDL's first, the right (the source's own presses,
//      `textureSecondaryDown`) its third;
//    - the mouse moving over the view is Kivy's motion (its hover, its
//      `mouse_pos`), and leaving it Kivy's window leave;
//    - the wheel is one SDL wheel step per event, at the last pointer
//      position;
//    - keys are SDL's key and text events (KivyKeyboard); the Edit menu's
//      commands, which never come as key presses on macOS, are the shortcut
//      keys they stand for.
//

import CKivyNUI
import NucleantUI

@MainActor
final class KivyInput {
    /// Where the events go: the host's queue, which Kivy reads on its tick.
    let send: (KivyNUIEvent) -> Void
    let keyboard: KivyKeyboard

    /// Where the pointer last was over the view: where the wheel turns.
    private var pointer: Point = .zero

    init(send: @escaping (KivyNUIEvent) -> Void) {
        self.send = send
        self.keyboard = KivyKeyboard(send: send)
    }

    func handle(_ event: TextureInputEvent) {
        switch event {
        case .pointerMoved(let point), .pointerDragged(let point):
            mouse(KIVY_NUI_EVENT_MOUSE_MOTION, at: point, button: 0)
        case .pointerExited:
            var leave = KivyNUIEvent()
            leave.type = KIVY_NUI_EVENT_WINDOW_LEAVE
            send(leave)
        case .pointerDown(let point):
            press(1, at: point)
        case .pointerUp(let point, _):
            release(1, at: point)
        case .scroll(let dx, let dy):
            scroll(dx: dx, dy: dy)
        case .keyDown(let keyCode, let characters, let modifiers):
            keyboard.keyDown(keyCode: keyCode, characters: characters, modifiers: modifiers)
        case .keyUp(let keyCode, let characters, let modifiers):
            keyboard.keyUp(keyCode: keyCode, characters: characters, modifiers: modifiers)
        case .focusChanged:
            break
        case .edit(let command):
            edit(command)
        }
    }

    /// The right button went down on the view: SDL's third.
    func secondaryDown(at point: Point) {
        press(3, at: point)
    }

    func secondaryUp(at point: Point) {
        release(3, at: point)
    }

    // MARK: - Mouse

    private func press(_ button: UInt8, at point: Point) {
        mouse(KIVY_NUI_EVENT_MOUSE_MOTION, at: point, button: 0)
        mouse(KIVY_NUI_EVENT_MOUSE_BUTTON_DOWN, at: point, button: button)
    }

    private func release(_ button: UInt8, at point: Point) {
        mouse(KIVY_NUI_EVENT_MOUSE_BUTTON_UP, at: point, button: button)
    }

    private func mouse(_ type: KivyNUIEventType, at point: Point, button: UInt8) {
        pointer = point
        var event = KivyNUIEvent()
        event.type = type
        event.mouse = KivyNUIMouseEvent(x: Int32(point.x.rounded()), y: Int32(point.y.rounded()), button: button)
        send(event)
    }

    /// SDL's signs, AppKit's deltas (which `dx`/`dy` follow): y as is, x
    /// negated. One axis, the one moved more: Kivy reads one per event.
    private func scroll(dx: Double, dy: Double) {
        guard dx != 0 || dy != 0 else { return }
        let x = Int32(pointer.x.rounded()), y = Int32(pointer.y.rounded())
        var event = KivyNUIEvent()
        event.type = KIVY_NUI_EVENT_MOUSE_WHEEL
        event.wheel = abs(dx) > abs(dy)
            ? KivyNUIWheelEvent(x: dx > 0 ? -1 : 1, y: 0, mouse_x: x, mouse_y: y)
            : KivyNUIWheelEvent(x: 0, y: dy > 0 ? 1 : -1, mouse_x: x, mouse_y: y)
        send(event)
    }

    // MARK: - Keys

    /// The shortcut an Edit menu command stands for, pressed and let go.
    private func edit(_ command: EditCommand) {
        let (keyCode, characters, modifiers): (UInt16, String, EventModifiers) = switch command {
        case .undo: (0x06, "z", [.command])
        case .redo: (0x06, "z", [.command, .shift])
        case .cut: (0x07, "x", [.command])
        case .copy: (0x08, "c", [.command])
        case .paste: (0x09, "v", [.command])
        case .selectAll: (0x00, "a", [.command])
        }
        keyboard.keyDown(keyCode: keyCode, characters: characters, modifiers: modifiers)
        keyboard.keyUp(keyCode: keyCode, characters: characters, modifiers: modifiers)
    }
}

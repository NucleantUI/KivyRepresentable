'''
Kivy's `nui` window and cgl backend against a host registered from Python.

Plays the part of the Swift host through ctypes: registers a KivyNUIHost
with libCKivyNUI, opens windows (KivyNUIWindowHost), runs an app in each
(window_nui `run_app`), pushes events into a window's queue and ticks it, the
way the host's DisplaySync callbacks will. Each test runs in its own Python
process, because Kivy's GL backend is chosen once per process.

Needs `swift build --product CKivyNUI` and Kivy (src) built with USE_NUI=1
(see kivy-notes.md). Run from the package root:

    python3 Tests/kivy/test_window_nui.py
'''

import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
# KIVY_NUI_INSTALLED=1: test the Kivy installed in this Python (the wheel)
# instead of the src checkout.
KIVY = None if os.environ.get('KIVY_NUI_INSTALLED') else os.path.join(ROOT, 'src')
LIB = os.path.join(ROOT, '.build', 'debug', 'libCKivyNUI.dylib')


# The host side, shared by every child process.
HOST = r'''
import ctypes, os, sys
if KIVY:
    sys.path.insert(0, KIVY)
lib = ctypes.CDLL(LIB)

class Metrics(ctypes.Structure):
    _fields_ = [('width', ctypes.c_int32), ('height', ctypes.c_int32),
                ('pixel_width', ctypes.c_int32), ('pixel_height', ctypes.c_int32),
                ('density', ctypes.c_float), ('dpi', ctypes.c_float)]

VOIDFN = ctypes.CFUNCTYPE(None, ctypes.c_void_p)
METRICSFN = ctypes.CFUNCTYPE(None, ctypes.c_void_p, ctypes.POINTER(Metrics))
TITLEFN = ctypes.CFUNCTYPE(None, ctypes.c_void_p, ctypes.c_char_p)
INTFN = ctypes.CFUNCTYPE(None, ctypes.c_void_p, ctypes.c_int)
BOOLFN = ctypes.CFUNCTYPE(None, ctypes.c_void_p, ctypes.c_bool)
CONTEXTFN = ctypes.CFUNCTYPE(ctypes.c_bool, ctypes.c_void_p)

class Host(ctypes.Structure):
    # The text and image callbacks stay NULL: Kivy's own providers then.
    _fields_ = [('context', ctypes.c_void_p), ('gl', ctypes.c_void_p),
                ('text_extents', ctypes.c_void_p), ('font_metrics', ctypes.c_void_p),
                ('draw_text', ctypes.c_void_p), ('image_size', ctypes.c_void_p),
                ('draw_image', ctypes.c_void_p), ('image_pixels', ctypes.c_void_p)]

class WindowHost(ctypes.Structure):
    _fields_ = [('context', ctypes.c_void_p),
                ('create_gl_context', CONTEXTFN), ('destroy_gl_context', VOIDFN),
                ('make_current', VOIDFN), ('present', VOIDFN),
                ('get_window_metrics', METRICSFN),
                ('set_title', TITLEFN), ('set_system_cursor', INTFN),
                ('set_cursor_visible', BOOLFN), ('show_keyboard', VOIDFN),
                ('hide_keyboard', VOIDFN), ('request_close', VOIDFN)]

class Mouse(ctypes.Structure):
    _fields_ = [('x', ctypes.c_int32), ('y', ctypes.c_int32), ('button', ctypes.c_uint8)]

class Payload(ctypes.Union):
    _fields_ = [('mouse', Mouse), ('_size', ctypes.c_char * 32), ('_align', ctypes.c_int64)]

class Event(ctypes.Structure):
    _fields_ = [('type', ctypes.c_int), ('u', Payload)]

# kivy_nui.h KivyNUIEventType order.
QUIT, MOUSE_MOTION, MOUSE_BUTTON_DOWN, MOUSE_BUTTON_UP = 1, 2, 3, 4

lib.kivy_nui_open_window.restype = ctypes.c_void_p
lib.kivy_nui_open_window.argtypes = [ctypes.POINTER(WindowHost)]
lib.kivy_nui_close_window.argtypes = [ctypes.c_void_p]
lib.kivy_nui_push_event.argtypes = [ctypes.c_void_p, ctypes.POINTER(Event)]
lib.kivy_nui_tick.argtypes = [ctypes.c_void_p, ctypes.c_double]

host = Host(None, GL_TABLE)
lib.kivy_nui_set_host(ctypes.byref(host))

# Which window was made current last: each tick makes its own current first.
current = []

class HostWindow:
    """One window of the host: its callbacks, what they saw, its queue."""

    def __init__(self, width, height, density=2.0):
        self.seen = {'presents': 0, 'titles': [], 'closes': 0}
        def _present(ctx): self.seen['presents'] += 1
        def _metrics(ctx, out):
            out.contents.width, out.contents.height = width, height
            out.contents.pixel_width = int(width * density)
            out.contents.pixel_height = int(height * density)
            out.contents.density, out.contents.dpi = density, 96 * density
        def _title(ctx, utf8): self.seen['titles'].append(utf8.decode())
        def _close(ctx): self.seen['closes'] += 1
        def _current(ctx): current.append(self)
        def _noop(ctx, *a): pass
        # Only the mock GL is used here, which never asks for a context.
        self.callbacks = [
            CONTEXTFN(lambda ctx: False), VOIDFN(_noop), VOIDFN(_current),
            VOIDFN(_present), METRICSFN(_metrics), TITLEFN(_title),
            INTFN(_noop), BOOLFN(_noop), VOIDFN(_noop), VOIDFN(_noop),
            VOIDFN(_close)]
        self.table = WindowHost(None, *self.callbacks)
        self.address = lib.kivy_nui_open_window(ctypes.byref(self.table))
        assert self.address

    def push(self, type_, x=0, y=0, button=0):
        e = Event()
        e.type = type_
        e.u.mouse = Mouse(x, y, button)
        lib.kivy_nui_push_event(self.address, ctypes.byref(e))

    def tick(self, n=1):
        for _ in range(n):
            lib.kivy_nui_tick(self.address, 1 / 60.)

    def click(self, x, y):
        self.push(MOUSE_BUTTON_DOWN, x, y, 1)
        self.push(MOUSE_BUTTON_UP, x, y, 1)

    def close(self):
        lib.kivy_nui_close_window(self.address)
'''


KIVY_ENV = r'''
os.environ['KIVY_WINDOW'] = 'nui'
os.environ['KIVY_GL_BACKEND'] = 'mock'   # no GL on the host here
os.environ['KIVY_NO_ARGS'] = '1'
os.environ['KIVY_NO_CONFIG'] = '1'
'''


# What both apps share: a plain module, imported once, so one list for all.
SHARED = r'''
presses = []
stops = []
'''

# A module the app imports: what it loads at import (a kv rule, a widget
# class) is the process's, so every app has it, once.
TAPWIDGETS = r'''
from kivy.lang import Builder
from kivy.uix.label import Label

Builder.load_string("""
<SharedLabel>:
    text: 'shared'
""")


class SharedLabel(Label):
    pass
'''

# The app, run as `__main__` by run_app: its kv rule and widget class are its
# own, loaded again by a second app of the same module.
TAPPER = r'''
from kivy.app import App
from kivy.core.window import Window
from kivy.lang import Builder
from kivy.uix.button import Button

import shared
from tapwidgets import SharedLabel

Builder.load_string("""
<TapButton>:
    text: 'tap'
""")


class TapButton(Button):
    def on_press(self):
        # `Window` is the app's own during its ticks.
        shared.presses.append(tuple(Window.system_size))


class Tapper(App):
    title = 'nui test'

    def build(self):
        return TapButton()

    def on_stop(self):
        shared.stops.append(tuple(Window.system_size))


Tapper().run()
'''


WINDOW_TEST = KIVY_ENV + r'''
from kivy.app import App
from kivy.core.window import Window
from kivy.core.window.window_nui import run_app, close_app
import shared

# The nui window makes none as Kivy starts: each app gets the host's.
assert not Window, Window

window = HostWindow(400, 300)
# Returns once the app is up: the host's ticks drive its loop from here.
context = run_app(window.address, 'tapper')
app_window = context['Window']
assert type(app_window).__name__ == 'WindowNUI', type(app_window)
assert app_window.system_size == [400, 300], app_window.system_size
assert app_window._density == 2.0, app_window._density
app = context['RunningApp'].app
assert type(app).__name__ == 'Tapper', app
# Outside the app's context, no app runs.
assert App.get_running_app() is None
with context:
    assert App.get_running_app() is app

window.tick(3)
assert window.seen['presents'] >= 1, window.seen
assert 'nui test' in window.seen['titles'], window.seen
assert current and all(w is window for w in current)

# A click in the middle of the window, in SDL's top-left coordinates.
window.click(200, 150)
window.tick(3)
assert shared.presses == [(400, 300)], shared.presses
# Kivy flipped y itself: 300 - 1 - 150 = 149 points, x2 density.
assert app_window.mouse_pos == (400, 298), app_window.mouse_pos

window.push(QUIT)
window.tick(2)
assert shared.stops == [(400, 300)], shared.stops
assert window.seen['closes'] >= 1, window.seen
assert context['RunningApp'].app is None
# The tick is unregistered: more ticks reach nothing.
window.tick(2)
close_app(window.address)
window.close()
print('OK')
'''


TWO_APPS_TEST = KIVY_ENV + r'''
from kivy.clock import Clock
from kivy.core.window.window_nui import run_app, close_app
import shared

first = HostWindow(400, 300)
second = HostWindow(200, 100)
# The same module, twice: two apps, side by side in this Python.
a = run_app(first.address, 'tapper')
b = run_app(second.address, 'tapper')

for context, size in ((a, [400, 300]), (b, [200, 100])):
    assert context['Window'].system_size == size, context['Window'].system_size
assert a['Window'] is not b['Window']
assert a['EventLoop'] is not b['EventLoop']
assert a['Clock'] is not b['Clock']
assert a['RunningApp'].app is not b['RunningApp'].app

# Each app's widget class is its own; the process has neither.
from kivy.context import get_default_context
process = get_default_context()
tap_a = a['Factory'].classes['TapButton']['cls']
tap_b = b['Factory'].classes['TapButton']['cls']
assert tap_a is not tap_b, (tap_a, tap_b)
assert 'TapButton' not in process['Factory'].classes
# What the imported module registered, every app has.
shared_label = process['Factory'].classes['SharedLabel']['cls']
assert a['Factory'].classes['SharedLabel']['cls'] is shared_label
assert b['Factory'].classes['SharedLabel']['cls'] is shared_label

# Each rule once in each app: the app's own, and the imported module's.
# (Widgets are made in an app: they need its window.)
with a:
    tap_in_a, label_in_a = tap_a(), shared_label()
with b:
    tap_in_b, label_in_b = tap_b(), shared_label()
def rules(context, widget):
    return len(context['Builder'].match(widget))
assert rules(a, tap_in_a) == rules(b, tap_in_b), (rules(a, tap_in_a), rules(b, tap_in_b))
assert rules(process, tap_in_a) == rules(a, tap_in_a) - 1
assert rules(a, label_in_a) == rules(b, label_in_b) == rules(process, label_in_a)

first.tick(3)
second.tick(3)
assert first.seen['presents'] >= 1 and second.seen['presents'] >= 1
# Each tick made its own window current.
assert current[-1] is second

# A click goes to the app of the window it is pushed into.
first.click(200, 150)
first.tick(2)
second.click(100, 50)
second.tick(2)
assert shared.presses == [(400, 300), (200, 100)], shared.presses

# What is scheduled outside the apps runs with their ticks.
ran = []
Clock.schedule_once(lambda dt: ran.append(dt), 0)
first.tick(2)
assert ran, ran

# Closing one app leaves the other running.
close_app(second.address)
second.close()
assert shared.stops == [(200, 100)], shared.stops
assert second.seen['closes'] >= 1, second.seen
first.click(200, 150)
first.tick(2)
assert shared.presses[-1] == (400, 300), shared.presses
assert a['RunningApp'].app is not None
second.tick(2)   # closed: nothing happens

close_app(first.address)
first.close()
assert shared.stops == [(200, 100), (400, 300)], shared.stops
print('OK')
'''


# A widget library: its kv rule and widget class load as it is imported,
# for the whole process.
PRESSWIDGETS = r'''
from kivy.core.window import Window
from kivy.lang import Builder
from kivy.uix.button import Button

import shared

Builder.load_string("""
<PressMe>:
    text: 'press me'

<PressCaption@Label>:
    text: 'a caption'
""")


class PressMe(Button):
    def on_press(self):
        # `Window` is the widget's own during its window's ticks.
        shared.presses.append(('PressMe', tuple(Window.system_size)))
'''

# kv text with a root widget, and a class of its own.
KV = r'''
#:import shared shared
#:import Window kivy.core.window.Window

<KvButton@Button>:
    on_press: shared.presses.append((self.text, tuple(Window.system_size)))

BoxLayout:
    KvButton:
        text: 'from kv'
'''


WIDGETS_TEST = KIVY_ENV + 'KV = {!r}\n'.format(KV) + r'''
from kivy.app import App
from kivy.core.window.window_nui import run_widget, run_kv, close_app
from kivy.context import get_default_context
import shared

# Kivy's warnings about kv and widget classes, from here on (the mock GL
# has its own).
import logging
from kivy.logger import Logger
warnings = []
class Warnings(logging.Handler):
    def emit(self, record):
        message = record.getMessage()
        if record.levelno >= logging.WARNING and message.startswith(('Factory:', 'Lang:')):
            warnings.append(message)
Logger.addHandler(Warnings())

first = HostWindow(300, 200)
second = HostWindow(200, 100)
# A widget class by its import path, and kv text: each in a window of its
# own, with no App.
a = run_widget(first.address, 'presswidgets.PressMe')
# The module's kv went into the window's Builder and the process's, its
# class (`<PressCaption@Label>`) into their Factories once, quietly.
assert not warnings, warnings
b = run_kv(second.address, KV)
process = get_default_context()

assert a['RunningApp'].app is None and b['RunningApp'].app is None
with a:
    assert App.get_running_app() is None
for context, size in ((a, [300, 200]), (b, [200, 100])):
    assert context['Window'].system_size == size, context['Window'].system_size
    assert context['EventLoop'].status == 'started', context['EventLoop'].status
assert a['Window'] is not b['Window'] and a['Clock'] is not b['Clock']

# The windows' roots: the class's instance, with its module's kv rule; the
# kv text's root rule.
(presser,) = a['Window'].children
assert type(presser).__name__ == 'PressMe', presser
assert presser.text == 'press me', presser.text
(box,) = b['Window'].children
assert type(box).__name__ == 'BoxLayout', box
(kv_button,) = box.children
assert kv_button.text == 'from kv', kv_button.text
# The kv text's class is its own: not the process's, not the other window's.
assert 'KvButton' in b['Factory'].classes
assert 'KvButton' not in process['Factory'].classes
assert 'KvButton' not in a['Factory'].classes
# The imported module's classes are the whole process's.
assert process['Factory'].classes['PressMe']['cls'] is type(presser)
assert b['Factory'].classes['PressMe']['cls'] is type(presser)
for context in (process, a, b):
    assert 'PressCaption' in context['Factory'].classes
with b:
    assert b['Factory'].PressCaption().text == 'a caption'
assert not warnings, warnings

first.tick(3)
second.tick(3)
assert first.seen['presents'] >= 1 and second.seen['presents'] >= 1

# Clicks reach the widget of the window they are pushed into.
first.click(150, 100)
first.tick(2)
second.click(100, 50)
second.tick(2)
assert shared.presses == [('PressMe', (300, 200)), ('from kv', (200, 100))], shared.presses

# Closing one leaves the other running.
close_app(first.address)
first.close()
assert a['EventLoop'].status != 'started', a['EventLoop'].status
assert first.seen['closes'] >= 1, first.seen
second.click(100, 50)
second.tick(2)
assert shared.presses[-1] == ('from kv', (200, 100)), shared.presses

# A quit from the host's window stops the widget's loop too.
second.push(QUIT)
second.tick(2)
assert b['EventLoop'].status != 'started', b['EventLoop'].status
assert second.seen['closes'] >= 1, second.seen
close_app(second.address)
second.close()

# What is no widget is refused.
third = HostWindow(100, 100)
try:
    run_widget(third.address, 'PressMe')
except ValueError:
    pass
else:
    raise AssertionError('a class with no module path was taken')
try:
    run_kv(third.address, '<Lone@Label>:\n    text: "no root"\n')
except ValueError:
    pass
else:
    raise AssertionError('kv text with no root widget was taken')
close_app(third.address)
third.close()
print('OK')
'''


GL_TEST = KIVY_ENV.replace("'mock'", "'nui'") + r'''
from kivy.graphics.cgl import cgl_init
cgl_init()

from kivy.graphics.opengl import glGetString, glClearColor, GL_VERSION
assert glGetString(GL_VERSION) == b'OpenGL ES 2.0 KivyRepresentable', glGetString(GL_VERSION)
glClearColor(0.25, 0.5, 0.75, 1.0)
assert clears == [(0.25, 0.5, 0.75, 1.0)], clears
print('OK')
'''


GL_TABLE = r'''
# KivyNUIGL: 129 function pointers; glGetString is member 0. glClearColor's
# index is looked up in the generated header so the test follows it.
import re
header = open(os.path.join(ROOT, 'dependencies', 'CKivyNUI', 'include', 'kivy_nui_gl.h')).read()
members = re.findall(r'\(\*(gl\w+)\)', header.split('typedef struct KivyNUIGL {')[1])
table = (ctypes.c_void_p * len(members))()

GETSTRING = ctypes.CFUNCTYPE(ctypes.c_void_p, ctypes.c_uint)
version = ctypes.c_char_p(b'OpenGL ES 2.0 KivyRepresentable')
get_string = GETSTRING(lambda name: ctypes.cast(version, ctypes.c_void_p).value)
table[members.index('glGetString')] = ctypes.cast(get_string, ctypes.c_void_p)

CLEARCOLOR = ctypes.CFUNCTYPE(None, ctypes.c_float, ctypes.c_float, ctypes.c_float, ctypes.c_float)
clears = []
clear_color = CLEARCOLOR(lambda r, g, b, a: clears.append((r, g, b, a)))
table[members.index('glClearColor')] = ctypes.cast(clear_color, ctypes.c_void_p)
GL_TABLE = ctypes.cast(table, ctypes.c_void_p)
'''


APP_MODULES = {'shared': SHARED, 'tapwidgets': TAPWIDGETS, 'tapper': TAPPER,
               'presswidgets': PRESSWIDGETS}


def run(name, body, gl_table='GL_TABLE = None'):
    prelude = 'import ctypes, os, sys\n' + \
        'ROOT, KIVY, LIB = {!r}, {!r}, {!r}\n'.format(ROOT, KIVY, LIB)
    source = prelude + gl_table + '\n' + HOST + body
    # Real files, not `-c`: App.run() looks up the App class's source file
    # for its .kv, and run_app runs an app's module by name; the script's
    # folder is on sys.path.
    with tempfile.TemporaryDirectory() as tmp:
        for module, module_source in APP_MODULES.items():
            with open(os.path.join(tmp, module + '.py'), 'w') as f:
                f.write(module_source)
        script = os.path.join(tmp, 'nui_child.py')
        with open(script, 'w') as f:
            f.write(source)
        result = subprocess.run([sys.executable, script],
                                capture_output=True, text=True, timeout=120)
    ok = result.returncode == 0 and result.stdout.strip().endswith('OK')
    print('{} {}'.format('PASS' if ok else 'FAIL', name))
    if not ok:
        print(result.stdout[-3000:])
        print(result.stderr[-3000:])
    return ok


if __name__ == '__main__':
    results = [
        run('window: an app runs from its window\'s ticks, click, quit', WINDOW_TEST),
        run('windows: two apps of one module side by side, each its own', TWO_APPS_TEST),
        run('widgets: a widget class and kv text, each in a window, no App', WIDGETS_TEST),
        run('cgl_nui: Kivy GL calls reach the host table', GL_TEST, GL_TABLE),
    ]
    sys.exit(0 if all(results) else 1)

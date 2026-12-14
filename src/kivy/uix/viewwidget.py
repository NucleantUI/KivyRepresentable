'''
NUI View
========

A NucleantUI view in a Kivy widget, for Kivy running inside a NucleantUI
app (the ``nui`` window of KivyRepresentable).

The view is the app's own: a Swift ``ViewWidget``, which a Swift model hands
Python. NucleantUI draws it straight into this widget's texture, and draws
it again when something the view read on its model changes::

    from kivy.uix.viewwidget import NUIView

    badge = TaskBadge()                 # a Swift @Observable @PyClass
    box.add_widget(NUIView(view=badge.view()))
    badge.done = 3                      # shown on the next frame

Kv Example::

    NUIView:
        view: app.badge.view()

The view is laid out at the widget's size in dp (NucleantUI's points) and
drawn at its size in pixels, again whenever the widget is resized. It takes
no input: touches stay with Kivy.
'''

__all__ = ('NUIView', )

import weakref

from kivy.clock import Clock
from kivy.graphics import Callback, Color, Rectangle
from kivy.graphics.opengl import (
    glBlendFuncSeparate, GL_ONE, GL_ONE_MINUS_SRC_ALPHA, GL_SRC_ALPHA)
from kivy.graphics.texture import Texture
from kivy.metrics import dp
from kivy.properties import ObjectProperty
from kivy.uix.widget import Widget


def _blend_premultiplied(instruction):
    # NucleantUI's pixels are premultiplied, as Skia draws them.
    glBlendFuncSeparate(GL_ONE, GL_ONE_MINUS_SRC_ALPHA, GL_ONE, GL_ONE)


def _blend_straight(instruction):
    # Back to Kivy's own blending, for what is drawn after.
    glBlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ONE, GL_ONE)


class NUIView(Widget):
    '''A Swift ``ViewWidget`` shown at the widget's size.
    '''

    view = ObjectProperty(None, allownone=True)
    '''The ``ViewWidget`` shown, or None for nothing.

    :attr:`view` is an :class:`~kivy.properties.ObjectProperty` and defaults
    to None.
    '''

    texture = ObjectProperty(None, allownone=True)
    '''The texture the view is drawn into, the widget's size in pixels.
    Made by the widget.

    :attr:`texture` is an :class:`~kivy.properties.ObjectProperty` and
    defaults to None.
    '''

    def __init__(self, **kwargs):
        super(NUIView, self).__init__(**kwargs)
        self._texture_size = None
        with self.canvas:
            Callback(_blend_premultiplied)
            Color(1, 1, 1, 1)
            self._rect = Rectangle(pos=self.pos, size=self.size)
            Callback(_blend_straight)
        self.fbind('pos', self._place)
        self.fbind('size', self._place)
        self.fbind('view', self._view_changed)

        # Asked every frame: Swift draws only a view something changed. The
        # clock holds the widget weakly; once it is gone, so is this.
        ref = weakref.ref(self)

        def update(dt):
            widget = ref()
            if widget is None:
                return False
            widget._update()

        Clock.schedule_interval(update, 0)

    def _place(self, *largs):
        self._rect.pos = self.pos
        self._rect.size = self.size

    def _view_changed(self, *largs):
        # Another view draws into a texture of its own.
        self._texture_size = None
        self.texture = None
        self._rect.texture = None
        self.canvas.ask_update()

    def _update(self):
        view = self.view
        if view is None:
            return
        size = (int(round(self.width)), int(round(self.height)))
        if size[0] < 1 or size[1] < 1:
            return
        texture = self.texture
        if texture is None or size != self._texture_size:
            texture = Texture.create(size=size, colorfmt='rgba')
            # NucleantUI's first row is its top, as in Kivy's image data.
            texture.flip_vertical()
            # The GL texture and its storage now, for the view to be drawn
            # into before Kivy first draws it.
            texture.bind()
            self._texture_size = size
            self.texture = texture
            self._rect.texture = texture
        if view.update(texture.id, dp(1)):
            self.canvas.ask_update()

"""
NGL/NUI: the GL context of a KivyRepresentable host.

What EGLANGLE (egl_backend/egl_angle.pyx) is to ANGLE, this is to the host's
GLES2 on Vulkan: a window asks it for its context before Kivy's first GL
call and hands it each finished frame. The host makes it — the window's
framebuffer 0, in the one GL context every app of the host draws in —
through the shared C api (kivy_nui.h), and the `nui` cgl backend
(cgl_nui.pyx) is the GL that draws into it.
"""

include "../../lib/kivy_nui.pxi"

from libc.stdint cimport uintptr_t


cdef class NGLNUI:

    def __cinit__(self, window):
        '''`window`: the address of the host's KivyNUIWindow.'''
        self._window = <void *><uintptr_t>window

    cpdef void create_context(self) except *:
        if self._alive:
            return
        if not kivy_nui_create_gl_context(<KivyNUIWindow *>self._window):
            raise Exception(
                'NGLNUI: the host could not create a GL context')
        self._alive = True

    cpdef void swap_buffers(self):
        if self._alive:
            kivy_nui_present(<KivyNUIWindow *>self._window)

    cpdef void destroy_context(self):
        if self._alive:
            kivy_nui_destroy_gl_context(<KivyNUIWindow *>self._window)
            self._alive = False

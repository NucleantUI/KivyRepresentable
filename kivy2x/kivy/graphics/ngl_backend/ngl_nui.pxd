cdef class NGLNUI:
    # The window (a KivyNUIWindow *, kivy_nui.h) whose framebuffer 0 the
    # context draws into.
    cdef void *_window
    cdef bint _alive

    cpdef void create_context(self) except *
    cpdef void swap_buffers(self)
    cpdef void destroy_context(self)

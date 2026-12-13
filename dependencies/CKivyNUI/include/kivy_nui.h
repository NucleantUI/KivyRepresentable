/*
 * kivy_nui.h — the shared C api between the Swift host and Kivy.
 *
 * One shared library, linked by both sides of the same process:
 *
 *   - the Swift host (KivyRepresentable), which owns the GPU and the
 *     display sync, implements the GL table on NucleantVulkan, and draws
 *     Kivy's output with its own shader node;
 *   - Kivy's Cython side (`cgl_nui.pyx`, `_window_nui.pyx`), which renders
 *     through it and reads its input from it as it did from SDL.
 *
 * Each side registers a table of callbacks with the library; the exported
 * `kivy_nui_*` functions forward to the other side's table. Whichever side
 * calls, it only ever talks to this library, never to the other side
 * directly.
 *
 * There is one host, and one Kivy GL context: the host's GLES2. Kivy runs
 * any number of apps in it, side by side in the same Python, each in a
 * window of its own (`KivyNUIWindow`): its own framebuffer 0, metrics,
 * event queue and tick.
 *
 * Order of events:
 *   1. The host registers itself (`kivy_nui_set_host`), then starts Python.
 *   2. For each app, the host opens a window (`kivy_nui_open_window`) and
 *      has Kivy run the app in it (window_nui.py `run_app`, given the
 *      window's address).
 *   3. Kivy picks the `nui` window / cgl backend (`kivy_nui_is_hosted`),
 *      asks for the window's GL context (`kivy_nui_create_gl_context`, from
 *      ngl_nui.pyx — what EGL is to ANGLE), copies the host's GLES2 table
 *      (`kivy_nui_gl`, kivy_nui_gl.h) into its own, and registers the
 *      window's tick (`kivy_nui_set_kivy`).
 *   4. Every display-sync frame the host calls `kivy_nui_tick` for each
 *      window; Kivy drains that window's `kivy_nui_poll_event`, runs the
 *      app's clock and draws, then calls `kivy_nui_present` for it.
 *
 * Everything here is called on the main thread.
 *
 * Coordinates: events carry *window-system* coordinates, top-left origin,
 * y down — exactly what SDL handed Kivy. Kivy's own code turns them into its
 * bottom-left space (`window_sdl2.py` `_fix_mouse_pos`, the mouse provider's
 * `1.0 - ny`, the touch provider's `1 - y`), so they must not be flipped
 * before they get here.
 *
 * Key codes, scan codes, modifier bits and mouse button numbers use SDL2's
 * values, so the window provider keeps Kivy's existing key mapping.
 */

#ifndef KIVY_NUI_H
#define KIVY_NUI_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "kivy_nui_gl.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KIVY_NUI_API __attribute__((visibility("default")))

#define KIVY_NUI_API_VERSION 2

/* MARK: - Window metrics */

typedef struct KivyNUIWindowMetrics {
    /* Window size in window-system units (points), as SDL_GetWindowSize. */
    int32_t width;
    int32_t height;
    /* Size of the shared render target in pixels, as SDL_GL_GetDrawableSize.
       This is what framebuffer 0 is in the GL table. */
    int32_t pixel_width;
    int32_t pixel_height;
    /* pixel_width / width. */
    float density;
    float dpi;
} KivyNUIWindowMetrics;

/* MARK: - Events (host -> Kivy) */

/* One per action `_window_sdl2.pyx` `poll()` returns, minus joysticks. */
typedef enum KivyNUIEventType {
    KIVY_NUI_EVENT_NONE = 0,
    KIVY_NUI_EVENT_QUIT,

    KIVY_NUI_EVENT_MOUSE_MOTION,
    KIVY_NUI_EVENT_MOUSE_BUTTON_DOWN,
    KIVY_NUI_EVENT_MOUSE_BUTTON_UP,
    KIVY_NUI_EVENT_MOUSE_WHEEL,

    KIVY_NUI_EVENT_FINGER_MOTION,
    KIVY_NUI_EVENT_FINGER_DOWN,
    KIVY_NUI_EVENT_FINGER_UP,

    KIVY_NUI_EVENT_KEY_DOWN,
    KIVY_NUI_EVENT_KEY_UP,
    KIVY_NUI_EVENT_TEXT_INPUT,
    KIVY_NUI_EVENT_TEXT_EDIT,

    KIVY_NUI_EVENT_WINDOW_EXPOSED,
    KIVY_NUI_EVENT_WINDOW_RESIZED,
    KIVY_NUI_EVENT_WINDOW_MINIMIZED,
    KIVY_NUI_EVENT_WINDOW_MAXIMIZED,
    KIVY_NUI_EVENT_WINDOW_RESTORED,
    KIVY_NUI_EVENT_WINDOW_SHOWN,
    KIVY_NUI_EVENT_WINDOW_HIDDEN,
    KIVY_NUI_EVENT_WINDOW_ENTER,
    KIVY_NUI_EVENT_WINDOW_LEAVE,
    KIVY_NUI_EVENT_WINDOW_FOCUS_GAINED,
    KIVY_NUI_EVENT_WINDOW_FOCUS_LOST,
    KIVY_NUI_EVENT_WINDOW_CLOSE,
    KIVY_NUI_EVENT_WINDOW_MOVED,
    KIVY_NUI_EVENT_WINDOW_DISPLAY_CHANGED,

    KIVY_NUI_EVENT_DROP_BEGIN,
    KIVY_NUI_EVENT_DROP_FILE,
    KIVY_NUI_EVENT_DROP_TEXT,
    KIVY_NUI_EVENT_DROP_END,

    KIVY_NUI_EVENT_APP_TERMINATING,
    KIVY_NUI_EVENT_APP_LOW_MEMORY,
    KIVY_NUI_EVENT_APP_WILL_ENTER_BACKGROUND,
    KIVY_NUI_EVENT_APP_DID_ENTER_BACKGROUND,
    KIVY_NUI_EVENT_APP_WILL_ENTER_FOREGROUND,
    KIVY_NUI_EVENT_APP_DID_ENTER_FOREGROUND,
} KivyNUIEventType;

/* SDL's text event size, so TEXT_INPUT / TEXT_EDIT carry the same chunks. */
#define KIVY_NUI_TEXT_SIZE 32

/* MOUSE_MOTION, MOUSE_BUTTON_*: window coordinates, top-left.
   button: 1 left, 2 middle, 3 right, 4, 5 (SDL numbering). */
typedef struct KivyNUIMouseEvent { int32_t x, y; uint8_t button; } KivyNUIMouseEvent;
/* MOUSE_WHEEL: deltas with SDL_MouseWheelEvent's sign convention, plus the
   cursor's window position (top-left) — what SDL's window asked
   SDL_GetMouseState for. */
typedef struct KivyNUIWheelEvent { int32_t x, y; int32_t mouse_x, mouse_y; } KivyNUIWheelEvent;
/* FINGER_*: normalized 0...1 over the window, top-left. */
typedef struct KivyNUIFingerEvent { int64_t finger_id; float x, y, pressure; } KivyNUIFingerEvent;
/* KEY_*: SDL2 keycode / scancode / KMOD_* bits. */
typedef struct KivyNUIKeyEvent { int32_t keycode; int32_t scancode; uint16_t mod; } KivyNUIKeyEvent;
/* TEXT_INPUT, TEXT_EDIT: NUL-terminated UTF-8. */
typedef struct KivyNUITextEvent { char utf8[KIVY_NUI_TEXT_SIZE]; } KivyNUITextEvent;
/* WINDOW_RESIZED (w, h), WINDOW_MOVED (x, y),
   WINDOW_DISPLAY_CHANGED (display index, unused). */
typedef struct KivyNUIWindowEvent { int32_t data1, data2; } KivyNUIWindowEvent;
/* DROP_FILE, DROP_TEXT: NUL-terminated UTF-8, owned by the library, valid
   until the next `kivy_nui_poll_event`. DROP_BEGIN: the cursor's window
   position (top-left) in x, y. */
typedef struct KivyNUIDropEvent { const char *utf8; int32_t x, y; } KivyNUIDropEvent;

typedef struct KivyNUIEvent {
    KivyNUIEventType type;
    union {
        KivyNUIMouseEvent  mouse;
        KivyNUIWheelEvent  wheel;
        KivyNUIFingerEvent finger;
        KivyNUIKeyEvent    key;
        KivyNUITextEvent   text;
        KivyNUIWindowEvent window;
        KivyNUIDropEvent   drop;
    };
} KivyNUIEvent;

/* MARK: - System cursors */

/* The names `window_sdl2.py` `set_system_cursor` accepts. */
typedef enum KivyNUICursor {
    KIVY_NUI_CURSOR_ARROW = 0,
    KIVY_NUI_CURSOR_IBEAM,
    KIVY_NUI_CURSOR_WAIT,
    KIVY_NUI_CURSOR_CROSSHAIR,
    KIVY_NUI_CURSOR_WAIT_ARROW,
    KIVY_NUI_CURSOR_SIZE_NWSE,
    KIVY_NUI_CURSOR_SIZE_NESW,
    KIVY_NUI_CURSOR_SIZE_WE,
    KIVY_NUI_CURSOR_SIZE_NS,
    KIVY_NUI_CURSOR_SIZE_ALL,
    KIVY_NUI_CURSOR_NO,
    KIVY_NUI_CURSOR_HAND,
} KivyNUICursor;

/* MARK: - Text and images */

/* A font as Kivy's text providers use it: its file and the label options
   that change how it is measured and drawn. */
typedef struct KivyNUIFont {
    /* The font file (Kivy's resolved `font_name_r`), UTF-8. */
    const char *path;
    /* Pixels. */
    float size;
    /* `font_hinting`: 0 none, 1 light, 2 normal, 3 mono. */
    int32_t hinting;
    /* `font_blended`: antialiased glyphs. */
    bool antialias;
    bool underline;
    bool strikethrough;
    /* `outline_width` in pixels, 0 for none. It grows the extents by twice
       its width, as Kivy's SDL2 provider does. */
    float outline_width;
} KivyNUIFont;

/* One `_render_text` call: `utf8` at (x, y), the top-left of its line box,
   in texture pixels with the first row at the top (Kivy's label textures
   are flipped, as its image data is). */
typedef struct KivyNUITextRun {
    const char *utf8;
    float x, y;
    float color[4];
    float outline_color[4];
    KivyNUIFont font;
} KivyNUITextRun;

/* MARK: - Host side (registered by KivyRepresentable) */

typedef struct KivyNUIHost {
    /* Passed back as the first argument of every callback. */
    void *context;

    /* GPU. The host's GLES2 implementation, the one GL context every
       window's app draws in; framebuffer 0 is the window being ticked's
       (`KivyNUIWindowHost`). See kivy_nui_gl.h. Must stay valid while the
       host is registered. */
    const KivyNUIGL *gl;

    /* Text and images, drawn by the host straight into a texture's image
       (texture = the GL name Kivy got from glGenTextures). Kivy's canvas
       then draws the texture as it draws any other. */
    /* Size of `utf8` in `font`: advance width, ascent + descent. */
    bool (*text_extents)(void *context, const KivyNUIFont *font, const char *utf8,
                         int32_t *width, int32_t *height);
    /* Pixels above and below the baseline, both positive. */
    bool (*font_metrics)(void *context, const KivyNUIFont *font,
                         int32_t *ascent, int32_t *descent);
    /* Clears `texture` and draws `runs` into it. A texture with no storage
       yet gets it at width x height. */
    bool (*draw_text)(void *context, uint32_t texture, int32_t width, int32_t height,
                      const KivyNUITextRun *runs, int32_t count);
    /* Size of the encoded image (PNG, JPEG, WebP, ...) in `data`. */
    bool (*image_size)(void *context, const void *data, size_t size,
                       int32_t *width, int32_t *height);
    /* Decodes `data` and draws it into `texture` at its top-left, the rest
       cleared. A texture with no storage yet gets it at width x height. */
    bool (*draw_image)(void *context, uint32_t texture, int32_t width, int32_t height,
                       const void *data, size_t size);
    /* Decodes `data` into `out`: width * height * 4 bytes, RGBA, straight
       alpha, first row at the top — for an image Kivy keeps the pixels of. */
    bool (*image_pixels)(void *context, const void *data, size_t size,
                         uint8_t *out, size_t out_size);
} KivyNUIHost;

/* Registers the host. Called once, before Python is started. The table is
   copied; NULL unregisters. */
KIVY_NUI_API void kivy_nui_set_host(const KivyNUIHost *host);

/* True once a host is registered: Kivy's `nui` window and cgl backend are
   only usable inside the Swift host. */
KIVY_NUI_API bool kivy_nui_is_hosted(void);

/* MARK: - Windows */

/* One of Kivy's windows: one app. Opened by the host, which hands its
   address to Kivy (window_nui.py `run_app`). Owned by the library, which
   frees it once the host has closed it and Kivy has let go of it. */
typedef struct KivyNUIWindow KivyNUIWindow;

/* The host's side of one window. */
typedef struct KivyNUIWindowHost {
    /* Passed back as the first argument of every callback. */
    void *context;

    /* Kivy's window wants its GL context (ngl_nui.pyx `create_context`),
       or is done with it. The host makes the window's framebuffer 0 then,
       at the window's pixel size, and drops it on destroy. False when it
       can't. */
    bool (*create_gl_context)(void *context);
    void (*destroy_gl_context)(void *context);
    /* Called before each of the window's ticks (`kivy_nui_tick`): the
       window's framebuffer 0 becomes the current one, what Kivy draws into
       until another window's is made current. */
    void (*make_current)(void *context);
    /* Kivy finished a frame into the window's framebuffer 0 (Window.flip). */
    void (*present)(void *context);

    void (*get_window_metrics)(void *context, KivyNUIWindowMetrics *out);
    void (*set_title)(void *context, const char *utf8);
    void (*set_system_cursor)(void *context, KivyNUICursor cursor);
    void (*set_cursor_visible)(void *context, bool visible);
    void (*show_keyboard)(void *context);
    void (*hide_keyboard)(void *context);
    /* Kivy asked to close (App.stop / Window.close). */
    void (*request_close)(void *context);
} KivyNUIWindowHost;

/* A new window. The table is copied. NULL when out of memory. */
KIVY_NUI_API KivyNUIWindow *kivy_nui_open_window(const KivyNUIWindowHost *host);
/* The host is done with `window`: its callbacks are no longer called, and
   events still queued are dropped. Kivy's calls on it do nothing from then
   on; the memory goes once Kivy has let go too (`kivy_nui_release_window`). */
KIVY_NUI_API void kivy_nui_close_window(KivyNUIWindow *window);

/* Kivy holds on to `window` (`_WindowNUIStorage`), so it outlives the
   host's close until Kivy lets go. */
KIVY_NUI_API void kivy_nui_retain_window(KivyNUIWindow *window);
KIVY_NUI_API void kivy_nui_release_window(KivyNUIWindow *window);

/* MARK: - Kivy side (registered by `_window_nui.pyx`) */

typedef struct KivyNUIKivy {
    /* Passed back as the first argument of every callback. */
    void *context;

    /* One display-sync frame. `dt` is seconds since the previous tick.
       Kivy drains the window's `kivy_nui_poll_event`, ticks the app's
       clock, draws and calls `kivy_nui_present` — what one pass of its own
       main loop did. */
    void (*tick)(void *context, double dt);
} KivyNUIKivy;

/* Registers Kivy's side of `window`. The table is copied; NULL
   unregisters. */
KIVY_NUI_API void kivy_nui_set_kivy(KivyNUIWindow *window, const KivyNUIKivy *kivy);

/* MARK: - Called by Kivy (forwarded to the host) */

/* The host's GLES2 table, for `cgl_nui.pyx` to copy into Kivy's
   `GLES2_Context`. NULL when no host is registered. */
KIVY_NUI_API const KivyNUIGL *kivy_nui_gl(void);
/* False when the window is closed or the host couldn't make one. */
KIVY_NUI_API bool kivy_nui_create_gl_context(KivyNUIWindow *window);
KIVY_NUI_API void kivy_nui_destroy_gl_context(KivyNUIWindow *window);
KIVY_NUI_API void kivy_nui_present(KivyNUIWindow *window);

/* All zero once the window is closed. */
KIVY_NUI_API void kivy_nui_get_window_metrics(KivyNUIWindow *window, KivyNUIWindowMetrics *out);
KIVY_NUI_API void kivy_nui_set_title(KivyNUIWindow *window, const char *utf8);
KIVY_NUI_API void kivy_nui_set_system_cursor(KivyNUIWindow *window, KivyNUICursor cursor);
KIVY_NUI_API void kivy_nui_set_cursor_visible(KivyNUIWindow *window, bool visible);
KIVY_NUI_API void kivy_nui_show_keyboard(KivyNUIWindow *window);
KIVY_NUI_API void kivy_nui_hide_keyboard(KivyNUIWindow *window);
KIVY_NUI_API void kivy_nui_request_close(KivyNUIWindow *window);

/* Text and images (see `KivyNUIHost`). False without a host. */
/* True when the registered host draws text and images (all of the calls
   below), which is when Kivy's `nui` text and image providers load. */
KIVY_NUI_API bool kivy_nui_has_text_and_images(void);
KIVY_NUI_API bool kivy_nui_text_extents(const KivyNUIFont *font, const char *utf8,
                                        int32_t *width, int32_t *height);
KIVY_NUI_API bool kivy_nui_font_metrics(const KivyNUIFont *font,
                                        int32_t *ascent, int32_t *descent);
KIVY_NUI_API bool kivy_nui_draw_text(uint32_t texture, int32_t width, int32_t height,
                                     const KivyNUITextRun *runs, int32_t count);
KIVY_NUI_API bool kivy_nui_image_size(const void *data, size_t size,
                                      int32_t *width, int32_t *height);
KIVY_NUI_API bool kivy_nui_draw_image(uint32_t texture, int32_t width, int32_t height,
                                      const void *data, size_t size);
KIVY_NUI_API bool kivy_nui_image_pixels(const void *data, size_t size,
                                        uint8_t *out, size_t out_size);

/* Takes the oldest event queued for `window` into `out`. False when the
   queue is empty, the way SDL_PollEvent returns 0. */
KIVY_NUI_API bool kivy_nui_poll_event(KivyNUIWindow *window, KivyNUIEvent *out);

/* MARK: - Called by the host (forwarded to Kivy) */

/* Queues an event for Kivy's next `kivy_nui_poll_event` on `window`.
   DROP_* strings are copied. */
KIVY_NUI_API void kivy_nui_push_event(KivyNUIWindow *window, const KivyNUIEvent *event);

/* Makes the window's framebuffer 0 current (the host's `make_current`),
   then runs Kivy's tick of `window`, if Kivy has registered one. Called
   from the host's DisplaySync callback. */
KIVY_NUI_API void kivy_nui_tick(KivyNUIWindow *window, double dt);

#ifdef __cplusplus
}
#endif

#endif /* KIVY_NUI_H */

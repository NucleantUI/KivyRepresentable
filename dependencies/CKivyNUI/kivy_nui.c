#include "kivy_nui.h"

#include <stdlib.h>
#include <string.h>

/* Everything here runs on the main thread (see kivy_nui.h), so no locks. */

static KivyNUIHost g_host;
static bool g_has_host = false;

/* MARK: - Registration */

void kivy_nui_set_host(const KivyNUIHost *host) {
    if (host) {
        g_host = *host;
        g_has_host = true;
    } else {
        memset(&g_host, 0, sizeof g_host);
        g_has_host = false;
    }
}

bool kivy_nui_is_hosted(void) {
    return g_has_host;
}

/* MARK: - Windows */

/* A growable ring of events. DROP_* strings are copied on push; the one
   handed out by the last poll is kept alive until the next poll. */
typedef struct KivyNUIQueue {
    KivyNUIEvent *events;
    size_t capacity;
    size_t head;
    size_t count;
    char *polled_drop;
} KivyNUIQueue;

struct KivyNUIWindow {
    KivyNUIWindowHost host;
    /* Cleared by kivy_nui_close_window: the host's callbacks are gone. */
    bool host_open;

    KivyNUIKivy kivy;
    bool has_kivy;

    KivyNUIQueue queue;

    /* The host's reference until it closes the window, plus Kivy's. */
    int references;
};

static bool is_drop_with_text(KivyNUIEventType type) {
    return type == KIVY_NUI_EVENT_DROP_FILE || type == KIVY_NUI_EVENT_DROP_TEXT;
}

static void queue_clear(KivyNUIQueue *queue) {
    for (size_t i = 0; i < queue->count; i++) {
        KivyNUIEvent *event = &queue->events[(queue->head + i) % queue->capacity];
        if (is_drop_with_text(event->type)) free((char *)event->drop.utf8);
    }
    free(queue->polled_drop);
    free(queue->events);
    memset(queue, 0, sizeof *queue);
}

KivyNUIWindow *kivy_nui_open_window(const KivyNUIWindowHost *host) {
    KivyNUIWindow *window = calloc(1, sizeof *window);
    if (!window) return NULL;
    if (host) window->host = *host;
    window->host_open = true;
    window->references = 1;
    return window;
}

static void release(KivyNUIWindow *window) {
    if (--window->references > 0) return;
    queue_clear(&window->queue);
    free(window);
}

void kivy_nui_close_window(KivyNUIWindow *window) {
    if (!window || !window->host_open) return;
    memset(&window->host, 0, sizeof window->host);
    window->host_open = false;
    queue_clear(&window->queue);
    release(window);
}

void kivy_nui_retain_window(KivyNUIWindow *window) {
    if (window) window->references++;
}

void kivy_nui_release_window(KivyNUIWindow *window) {
    if (window) release(window);
}

void kivy_nui_set_kivy(KivyNUIWindow *window, const KivyNUIKivy *kivy) {
    if (!window) return;
    if (kivy) {
        window->kivy = *kivy;
        window->has_kivy = true;
    } else {
        memset(&window->kivy, 0, sizeof window->kivy);
        window->has_kivy = false;
    }
}

/* MARK: - Kivy -> host */

const KivyNUIGL *kivy_nui_gl(void) {
    return g_has_host ? g_host.gl : NULL;
}

bool kivy_nui_create_gl_context(KivyNUIWindow *window) {
    return window && window->host.create_gl_context
        ? window->host.create_gl_context(window->host.context) : false;
}

void kivy_nui_destroy_gl_context(KivyNUIWindow *window) {
    if (window && window->host.destroy_gl_context) window->host.destroy_gl_context(window->host.context);
}

void kivy_nui_present(KivyNUIWindow *window) {
    if (window && window->host.present) window->host.present(window->host.context);
}

void kivy_nui_get_window_metrics(KivyNUIWindow *window, KivyNUIWindowMetrics *out) {
    if (!out) return;
    memset(out, 0, sizeof *out);
    if (window && window->host.get_window_metrics) window->host.get_window_metrics(window->host.context, out);
}

void kivy_nui_set_title(KivyNUIWindow *window, const char *utf8) {
    if (window && window->host.set_title) window->host.set_title(window->host.context, utf8 ? utf8 : "");
}

void kivy_nui_set_system_cursor(KivyNUIWindow *window, KivyNUICursor cursor) {
    if (window && window->host.set_system_cursor) window->host.set_system_cursor(window->host.context, cursor);
}

void kivy_nui_set_cursor_visible(KivyNUIWindow *window, bool visible) {
    if (window && window->host.set_cursor_visible) window->host.set_cursor_visible(window->host.context, visible);
}

void kivy_nui_show_keyboard(KivyNUIWindow *window) {
    if (window && window->host.show_keyboard) window->host.show_keyboard(window->host.context);
}

void kivy_nui_hide_keyboard(KivyNUIWindow *window) {
    if (window && window->host.hide_keyboard) window->host.hide_keyboard(window->host.context);
}

void kivy_nui_request_close(KivyNUIWindow *window) {
    if (window && window->host.request_close) window->host.request_close(window->host.context);
}

/* MARK: - Text and images (Kivy -> host) */

bool kivy_nui_has_text_and_images(void) {
    return g_has_host && g_host.text_extents && g_host.font_metrics && g_host.draw_text
        && g_host.image_size && g_host.draw_image && g_host.image_pixels;
}

bool kivy_nui_text_extents(const KivyNUIFont *font, const char *utf8, int32_t *width, int32_t *height) {
    return g_host.text_extents ? g_host.text_extents(g_host.context, font, utf8, width, height) : false;
}

bool kivy_nui_font_metrics(const KivyNUIFont *font, int32_t *ascent, int32_t *descent) {
    return g_host.font_metrics ? g_host.font_metrics(g_host.context, font, ascent, descent) : false;
}

bool kivy_nui_draw_text(uint32_t texture, int32_t width, int32_t height, const KivyNUITextRun *runs, int32_t count) {
    return g_host.draw_text ? g_host.draw_text(g_host.context, texture, width, height, runs, count) : false;
}

bool kivy_nui_image_size(const void *data, size_t size, int32_t *width, int32_t *height) {
    return g_host.image_size ? g_host.image_size(g_host.context, data, size, width, height) : false;
}

bool kivy_nui_draw_image(uint32_t texture, int32_t width, int32_t height, const void *data, size_t size) {
    return g_host.draw_image ? g_host.draw_image(g_host.context, texture, width, height, data, size) : false;
}

bool kivy_nui_image_pixels(const void *data, size_t size, uint8_t *out, size_t out_size) {
    return g_host.image_pixels ? g_host.image_pixels(g_host.context, data, size, out, out_size) : false;
}

/* MARK: - Event queue (host pushes, Kivy polls) */

static bool grow(KivyNUIQueue *queue) {
    size_t capacity = queue->capacity ? queue->capacity * 2 : 64;
    KivyNUIEvent *events = malloc(capacity * sizeof *events);
    if (!events) return false;
    for (size_t i = 0; i < queue->count; i++) {
        events[i] = queue->events[(queue->head + i) % queue->capacity];
    }
    free(queue->events);
    queue->events = events;
    queue->capacity = capacity;
    queue->head = 0;
    return true;
}

void kivy_nui_push_event(KivyNUIWindow *window, const KivyNUIEvent *event) {
    if (!window || !window->host_open || !event || event->type == KIVY_NUI_EVENT_NONE) return;
    KivyNUIQueue *queue = &window->queue;
    if (queue->count == queue->capacity && !grow(queue)) return;

    KivyNUIEvent copy = *event;
    if (is_drop_with_text(copy.type)) {
        copy.drop.utf8 = strdup(copy.drop.utf8 ? copy.drop.utf8 : "");
        if (!copy.drop.utf8) return;
    }
    if (copy.type == KIVY_NUI_EVENT_TEXT_INPUT || copy.type == KIVY_NUI_EVENT_TEXT_EDIT) {
        copy.text.utf8[KIVY_NUI_TEXT_SIZE - 1] = '\0';
    }
    queue->events[(queue->head + queue->count) % queue->capacity] = copy;
    queue->count++;
}

bool kivy_nui_poll_event(KivyNUIWindow *window, KivyNUIEvent *out) {
    if (!window) return false;
    KivyNUIQueue *queue = &window->queue;
    free(queue->polled_drop);
    queue->polled_drop = NULL;

    if (queue->count == 0 || !out) return false;
    *out = queue->events[queue->head];
    queue->head = (queue->head + 1) % queue->capacity;
    queue->count--;

    if (is_drop_with_text(out->type)) {
        queue->polled_drop = (char *)out->drop.utf8;
    }
    return true;
}

/* MARK: - Host -> Kivy */

void kivy_nui_tick(KivyNUIWindow *window, double dt) {
    if (!window || !window->has_kivy || !window->kivy.tick) return;
    if (window->host.make_current) window->host.make_current(window->host.context);
    window->kivy.tick(window->kivy.context, dt);
}

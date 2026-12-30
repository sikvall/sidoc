#ifndef SIDOC_WATCHER_H
#define SIDOC_WATCHER_H

#include <stddef.h>

typedef enum {
    WATCH_INPUT = 0,
    WATCH_CONFIG = 1
} watch_kind_t;

typedef enum {
    EVENT_MD_CHANGED = 0,
    EVENT_CONFIG_CHANGED = 1,
    EVENT_DIR_ADDED = 2,
    EVENT_MD_REMOVED = 3
} watch_event_kind_t;

typedef void (*watch_event_cb)(watch_event_kind_t kind, const char *path, void *userdata);

typedef struct watcher watcher_t;

watcher_t *watcher_create(void);
void watcher_destroy(watcher_t *w);
int watcher_fd(const watcher_t *w);
int watcher_add_recursive(watcher_t *w, const char *root_dir, watch_kind_t kind);
int watcher_process_events(watcher_t *w, watch_event_cb cb, void *userdata);

#endif /* SIDOC_WATCHER_H */

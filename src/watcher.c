#include "watcher.h"

#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <stdalign.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <unistd.h>

#ifndef PATH_MAX
#define PATH_MAX 4096
#endif

typedef struct {
    int wd;
    char *path;
    watch_kind_t kind;
} watch_entry_t;

struct watcher {
    int fd;
    watch_entry_t *entries;
    size_t count;
    size_t capacity;
};

static char *dup_str(const char *s) {
    size_t len = strlen(s) + 1;
    char *copy = malloc(len);
    if (copy) {
        memcpy(copy, s, len);
    }
    return copy;
}

static bool has_suffix(const char *str, const char *suffix) {
    size_t slen = strlen(str);
    size_t suflen = strlen(suffix);
    if (suflen > slen) {
        return false;
    }
    return strcmp(str + slen - suflen, suffix) == 0;
}

static bool is_ignored_name(const char *name) {
    if (!name || name[0] == '\0') {
        return true;
    }
    if (name[0] == '.' || name[0] == '#') {
        return true;
    }
    if (has_suffix(name, "~") || has_suffix(name, ".swp") ||
        has_suffix(name, ".tmp") || has_suffix(name, ".part")) {
        return true;
    }
    return false;
}

static watch_entry_t *find_by_wd(watcher_t *w, int wd) {
    for (size_t i = 0; i < w->count; ++i) {
        if (w->entries[i].wd == wd) {
            return &w->entries[i];
        }
    }
    return NULL;
}

static void remove_by_wd(watcher_t *w, int wd) {
    for (size_t i = 0; i < w->count; ++i) {
        if (w->entries[i].wd == wd) {
            free(w->entries[i].path);
            if (i + 1 < w->count) {
                w->entries[i] = w->entries[w->count - 1];
            }
            w->count--;
            return;
        }
    }
}

static int add_single_watch(watcher_t *w, const char *dir_path, watch_kind_t kind) {
    uint32_t mask = IN_CLOSE_WRITE | IN_MOVED_TO | IN_MOVED_FROM | IN_CREATE |
                    IN_DELETE | IN_DELETE_SELF | IN_MOVE_SELF;
    int wd = inotify_add_watch(w->fd, dir_path, mask);
    if (wd < 0) {
        fprintf(stderr, "[sidocd] warning: inotify_add_watch('%s') failed: %s\n",
                dir_path, strerror(errno));
        return -1;
    }

    watch_entry_t *existing = find_by_wd(w, wd);
    if (existing) {
        char *new_path = dup_str(dir_path);
        if (!new_path) {
            return -1;
        }
        free(existing->path);
        existing->path = new_path;
        existing->kind = kind;
        return 0;
    }

    if (w->count == w->capacity) {
        size_t new_cap = (w->capacity == 0) ? 16 : w->capacity * 2;
        watch_entry_t *grown = realloc(w->entries, new_cap * sizeof(watch_entry_t));
        if (!grown) {
            return -1;
        }
        w->entries = grown;
        w->capacity = new_cap;
    }

    char *copy = dup_str(dir_path);
    if (!copy) {
        return -1;
    }

    w->entries[w->count].wd = wd;
    w->entries[w->count].path = copy;
    w->entries[w->count].kind = kind;
    w->count++;
    return 0;
}

watcher_t *watcher_create(void) {
    int fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (fd < 0) {
        perror("inotify_init1");
        return NULL;
    }
    watcher_t *w = calloc(1, sizeof(*w));
    if (!w) {
        close(fd);
        return NULL;
    }
    w->fd = fd;
    return w;
}

void watcher_destroy(watcher_t *w) {
    if (!w) {
        return;
    }
    for (size_t i = 0; i < w->count; ++i) {
        free(w->entries[i].path);
    }
    free(w->entries);
    if (w->fd >= 0) {
        close(w->fd);
    }
    free(w);
}

int watcher_fd(const watcher_t *w) {
    return w ? w->fd : -1;
}

int watcher_add_recursive(watcher_t *w, const char *root_dir, watch_kind_t kind) {
    if (!w || !root_dir) {
        return -1;
    }
    if (add_single_watch(w, root_dir, kind) < 0) {
        return -1;
    }

    DIR *dir = opendir(root_dir);
    if (!dir) {
        return -1;
    }

    struct dirent *de;
    while ((de = readdir(dir)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) {
            continue;
        }
        if (de->d_name[0] == '.') {
            continue;
        }

        char child[PATH_MAX];
        int n = snprintf(child, sizeof(child), "%s/%s", root_dir, de->d_name);
        if (n < 0 || (size_t)n >= sizeof(child)) {
            continue;
        }

        struct stat st;
        if (lstat(child, &st) == 0 && S_ISDIR(st.st_mode)) {
            watcher_add_recursive(w, child, kind);
        }
    }

    closedir(dir);
    return 0;
}

/* Map a sidecar config file (<stem>.yaml, <stem>.pdf.yaml, <stem>.epub.yaml)
 * to its sibling <stem>.md if it exists. */
static bool resolve_sidecar_md(const char *full_path, char *out_md, size_t out_size) {
    const char *suffixes[] = { ".pdf.yaml", ".epub.yaml", ".yaml" };
    for (size_t i = 0; i < sizeof(suffixes) / sizeof(suffixes[0]); ++i) {
        if (has_suffix(full_path, suffixes[i])) {
            size_t stem_len = strlen(full_path) - strlen(suffixes[i]);
            int n = snprintf(out_md, out_size, "%.*s.md", (int)stem_len, full_path);
            if (n > 0 && (size_t)n < out_size && access(out_md, F_OK) == 0) {
                return true;
            }
            return false;
        }
    }
    return false;
}

int watcher_process_events(watcher_t *w, watch_event_cb cb, void *userdata) {
    if (!w) {
        return -1;
    }

    alignas(struct inotify_event) char buf[8192];
    for (;;) {
        ssize_t len = read(w->fd, buf, sizeof(buf));
        if (len < 0) {
            if (errno == EAGAIN || errno == EWOULDBLOCK) {
                return 0;
            }
            if (errno == EINTR) {
                continue;
            }
            return -1;
        }
        if (len == 0) {
            return 0;
        }

        const char *ptr = buf;
        while (ptr < buf + len) {
            const struct inotify_event *ev = (const struct inotify_event *)ptr;
            ptr += sizeof(struct inotify_event) + ev->len;

            if (ev->mask & IN_IGNORED) {
                remove_by_wd(w, ev->wd);
                continue;
            }

            watch_entry_t *entry = find_by_wd(w, ev->wd);
            if (!entry) {
                continue;
            }

            if (ev->len == 0 || is_ignored_name(ev->name)) {
                continue;
            }

            char full_path[PATH_MAX];
            int n = snprintf(full_path, sizeof(full_path), "%s/%s", entry->path, ev->name);
            if (n < 0 || (size_t)n >= sizeof(full_path)) {
                continue;
            }

            if (ev->mask & IN_ISDIR) {
                if (ev->mask & (IN_CREATE | IN_MOVED_TO)) {
                    watch_kind_t k = entry->kind;
                    watcher_add_recursive(w, full_path, k);
                    if (cb) {
                        if (k == WATCH_CONFIG) {
                            cb(EVENT_CONFIG_CHANGED, full_path, userdata);
                        } else {
                            cb(EVENT_DIR_ADDED, full_path, userdata);
                        }
                    }
                }
                continue;
            }

            if (ev->mask & (IN_DELETE | IN_MOVED_FROM)) {
                /* If a chapter file inside a book directory is removed/moved out,
                 * let the callback decide whether a parent book.yaml should rebuild. */
                if (entry->kind == WATCH_INPUT && has_suffix(ev->name, ".md")) {
                    if (cb) {
                        cb(EVENT_MD_REMOVED, full_path, userdata);
                    }
                }
                continue;
            }

            if (!(ev->mask & (IN_CLOSE_WRITE | IN_MOVED_TO))) {
                continue;
            }

            if (entry->kind == WATCH_CONFIG) {
                if (cb) {
                    cb(EVENT_CONFIG_CHANGED, full_path, userdata);
                }
            } else {
                if (has_suffix(ev->name, ".md") ||
                    strcmp(ev->name, "book.yaml") == 0 ||
                    strcmp(ev->name, "book.pdf.yaml") == 0 ||
                    strcmp(ev->name, "book.epub.yaml") == 0 ||
                    has_suffix(ev->name, ".css") ||
                    has_suffix(ev->name, ".tex") ||
                    has_suffix(ev->name, ".png") ||
                    has_suffix(ev->name, ".jpg") ||
                    has_suffix(ev->name, ".jpeg") ||
                    has_suffix(ev->name, ".svg")) {
                    if (cb) {
                        cb(EVENT_MD_CHANGED, full_path, userdata);
                    }
                } else {
                    char sibling_md[PATH_MAX];
                    if (resolve_sidecar_md(full_path, sibling_md, sizeof(sibling_md))) {
                        if (cb) {
                            cb(EVENT_MD_CHANGED, sibling_md, userdata);
                        }
                    }
                }
            }
        }
    }
}

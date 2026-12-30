#include "queue.h"

#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

uint64_t monotonic_ms(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
        return 0;
    }
    return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)(ts.tv_nsec / 1000000L);
}

static char *dup_str(const char *s) {
    size_t len = strlen(s) + 1;
    char *copy = malloc(len);
    if (copy) {
        memcpy(copy, s, len);
    }
    return copy;
}

void queue_init(job_queue_t *q) {
    q->items = NULL;
    q->count = 0;
    q->capacity = 0;
    q->running = 0;
}

void queue_destroy(job_queue_t *q) {
    if (!q) {
        return;
    }
    for (size_t i = 0; i < q->count; ++i) {
        free(q->items[i].path);
    }
    free(q->items);
    q->items = NULL;
    q->count = 0;
    q->capacity = 0;
    q->running = 0;
}

int queue_schedule(job_queue_t *q, const char *path, uint64_t now_ms, uint64_t debounce_ms) {
    if (!q || !path) {
        return -1;
    }

    for (size_t i = 0; i < q->count; ++i) {
        if (strcmp(q->items[i].path, path) == 0) {
            if (q->items[i].state == JOB_PENDING) {
                q->items[i].due_ms = now_ms + debounce_ms;
            } else if (q->items[i].state == JOB_RUNNING) {
                q->items[i].state = JOB_DIRTY;
            }
            return 0;
        }
    }

    if (q->count == q->capacity) {
        size_t new_cap = (q->capacity == 0) ? 16 : q->capacity * 2;
        job_t *grown = realloc(q->items, new_cap * sizeof(job_t));
        if (!grown) {
            return -1;
        }
        q->items = grown;
        q->capacity = new_cap;
    }

    char *copy = dup_str(path);
    if (!copy) {
        return -1;
    }

    q->items[q->count].path = copy;
    q->items[q->count].state = JOB_PENDING;
    q->items[q->count].due_ms = now_ms + debounce_ms;
    q->items[q->count].pid = -1;
    q->count++;
    return 0;
}

int queue_next_timeout_ms(const job_queue_t *q, uint64_t now_ms, size_t max_jobs) {
    if (!q || q->running >= max_jobs) {
        return -1;
    }

    uint64_t min_wait = UINT64_MAX;
    for (size_t i = 0; i < q->count; ++i) {
        if (q->items[i].state == JOB_PENDING) {
            if (q->items[i].due_ms <= now_ms) {
                return 0;
            }
            uint64_t diff = q->items[i].due_ms - now_ms;
            if (diff < min_wait) {
                min_wait = diff;
            }
        }
    }

    if (min_wait == UINT64_MAX) {
        return -1;
    }
    if (min_wait > (uint64_t)INT_MAX) {
        return INT_MAX;
    }
    return (int)min_wait;
}

job_t *queue_pop_ready(job_queue_t *q, uint64_t now_ms, size_t max_jobs) {
    if (!q || q->running >= max_jobs) {
        return NULL;
    }

    for (size_t i = 0; i < q->count; ++i) {
        if (q->items[i].state == JOB_PENDING && q->items[i].due_ms <= now_ms) {
            q->items[i].state = JOB_RUNNING;
            q->running++;
            return &q->items[i];
        }
    }
    return NULL;
}

void queue_on_exit(job_queue_t *q, pid_t pid, uint64_t now_ms, uint64_t debounce_ms) {
    if (!q || pid <= 0) {
        return;
    }

    for (size_t i = 0; i < q->count; ++i) {
        if (q->items[i].pid == pid &&
            (q->items[i].state == JOB_RUNNING || q->items[i].state == JOB_DIRTY)) {
            if (q->running > 0) {
                q->running--;
            }
            q->items[i].pid = -1;
            if (q->items[i].state == JOB_DIRTY) {
                q->items[i].state = JOB_PENDING;
                q->items[i].due_ms = now_ms + debounce_ms;
            } else {
                free(q->items[i].path);
                if (i + 1 < q->count) {
                    q->items[i] = q->items[q->count - 1];
                }
                q->count--;
            }
            return;
        }
    }
}

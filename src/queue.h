#ifndef SIDOC_QUEUE_H
#define SIDOC_QUEUE_H

#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

typedef enum {
    JOB_PENDING = 0,
    JOB_RUNNING = 1,
    JOB_DIRTY = 2
} job_state_t;

typedef struct {
    char *path;
    job_state_t state;
    uint64_t due_ms;
    pid_t pid;
} job_t;

typedef struct {
    job_t *items;
    size_t count;
    size_t capacity;
    size_t running;
} job_queue_t;

uint64_t monotonic_ms(void);

void queue_init(job_queue_t *q);
void queue_destroy(job_queue_t *q);
int queue_schedule(job_queue_t *q, const char *path, uint64_t now_ms, uint64_t debounce_ms);
int queue_next_timeout_ms(const job_queue_t *q, uint64_t now_ms, size_t max_jobs);
job_t *queue_pop_ready(job_queue_t *q, uint64_t now_ms, size_t max_jobs);
void queue_on_exit(job_queue_t *q, pid_t pid, uint64_t now_ms, uint64_t debounce_ms);

#endif /* SIDOC_QUEUE_H */

#include "queue.h"
#include "watcher.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#ifndef PATH_MAX
#define PATH_MAX 4096
#endif

#ifndef SIDOC_VERSION
#define SIDOC_VERSION "0.1.0"
#endif

typedef struct {
    char input_dir[PATH_MAX];
    char output_dir[PATH_MAX];
    char config_dir[PATH_MAX];
    char renderer_path[PATH_MAX];
    char pidfile[PATH_MAX];
    char logfile[PATH_MAX];
    bool daemon_mode;
    bool initial_scan;
    size_t max_jobs;
    uint64_t debounce_ms;
} config_t;

typedef struct {
    const config_t *cfg;
    job_queue_t *queue;
} app_ctx_t;

static int g_sigpipe[2] = { -1, -1 };
static volatile sig_atomic_t g_stop = 0;

static void signal_handler(int signo) {
    int saved = errno;
    if (signo == SIGINT || signo == SIGTERM) {
        g_stop = 1;
    }
    if (g_sigpipe[1] >= 0) {
        char b = (char)signo;
        ssize_t unused = write(g_sigpipe[1], &b, 1);
        (void)unused;
    }
    errno = saved;
}

static void log_msg(const char *level, const char *fmt, const char *arg) {
    time_t now = time(NULL);
    struct tm tm_now;
    char tbuf[32] = "unknown";
    if (localtime_r(&now, &tm_now) != NULL) {
        strftime(tbuf, sizeof(tbuf), "%Y-%m-%d %H:%M:%S", &tm_now);
    }
    if (arg) {
        fprintf(stderr, "[%s] [%s] ", tbuf, level);
        fprintf(stderr, fmt, arg);
        fputc('\n', stderr);
    } else {
        fprintf(stderr, "[%s] [%s] %s\n", tbuf, level, fmt);
    }
    fflush(stderr);
}

static bool has_md_suffix(const char *name) {
    size_t len = strlen(name);
    return len > 3 && strcmp(name + len - 3, ".md") == 0;
}

static bool has_suffix(const char *str, const char *suffix) {
    size_t slen = strlen(str);
    size_t suflen = strlen(suffix);
    if (suflen > slen) {
        return false;
    }
    return strcmp(str + slen - suflen, suffix) == 0;
}

/* Check if `path` (file or dir) is inside a book directory under `input_root`
 * (i.e. some directory strictly below `input_root` contains `book.yaml`). */
static bool find_book_manifest(const char *path, const char *input_root,
                               char *out_manifest, size_t out_size) {
    size_t root_len = strlen(input_root);
    if (strncmp(path, input_root, root_len) != 0 || path[root_len] != '/') {
        return false;
    }

    char cur[PATH_MAX];
    if (strlen(path) >= sizeof(cur)) {
        return false;
    }
    strcpy(cur, path);

    struct stat st;
    if (stat(cur, &st) != 0 || !S_ISDIR(st.st_mode)) {
        char *slash = strrchr(cur, '/');
        if (!slash) {
            return false;
        }
        *slash = '\0';
    }

    while (strlen(cur) > root_len && strncmp(cur, input_root, root_len) == 0 && cur[root_len] == '/') {
        char candidate[PATH_MAX];
        int n = snprintf(candidate, sizeof(candidate), "%s/book.yaml", cur);
        if (n > 0 && (size_t)n < sizeof(candidate) && access(candidate, F_OK) == 0) {
            if ((size_t)n < out_size) {
                strcpy(out_manifest, candidate);
                return true;
            }
            return false;
        }
        char *slash = strrchr(cur, '/');
        if (!slash || slash == cur) {
            break;
        }
        *slash = '\0';
    }

    return false;
}

/* Read optional top-level `output: <name>` from book.yaml. */
static bool read_book_output_name(const char *book_yaml, char *out_name, size_t out_size) {
    FILE *fp = fopen(book_yaml, "r");
    if (!fp) {
        return false;
    }
    char line[1024];
    bool found = false;
    while (fgets(line, sizeof(line), fp) != NULL) {
        if (strncmp(line, "output", 6) != 0) {
            continue;
        }
        char *p = line + 6;
        while (*p == ' ' || *p == '\t') {
            p++;
        }
        if (*p != ':') {
            continue;
        }
        p++;
        while (*p == ' ' || *p == '\t') {
            p++;
        }
        /* Strip trailing comment, newline, and whitespace */
        char *hash = strchr(p, '#');
        if (hash) {
            *hash = '\0';
        }
        size_t len = strlen(p);
        while (len > 0 && (p[len - 1] == '\n' || p[len - 1] == '\r' ||
                           p[len - 1] == ' ' || p[len - 1] == '\t')) {
            p[--len] = '\0';
        }
        if (len >= 2 && ((p[0] == '"' && p[len - 1] == '"') ||
                         (p[0] == '\'' && p[len - 1] == '\''))) {
            p[len - 1] = '\0';
            p++;
            len -= 2;
        }
        if (len > 5 && strcmp(p + len - 5, ".epub") == 0) {
            len -= 5;
            p[len] = '\0';
        } else if (len > 4 && strcmp(p + len - 4, ".pdf") == 0) {
            len -= 4;
            p[len] = '\0';
        }
        if (len > 0 && len < out_size) {
            strcpy(out_name, p);
            found = true;
            break;
        }
    }
    fclose(fp);
    return found;
}

/* Parse optional `formats:` from a YAML file or Markdown frontmatter.
 * Returns true if `formats:` was explicitly set, setting *out_epub / *out_pdf. */
static bool parse_formats_from_file(const char *path, bool is_md,
                                    bool *out_epub, bool *out_pdf) {
    FILE *fp = fopen(path, "r");
    if (!fp) {
        return false;
    }

    char line[1024];
    if (is_md) {
        if (!fgets(line, sizeof(line), fp)) {
            fclose(fp);
            return false;
        }
        char *s = line;
        while (*s == ' ' || *s == '\t') s++;
        if (strncmp(s, "---", 3) != 0 || (s[3] != '\n' && s[3] != '\r' && s[3] != '\0')) {
            fclose(fp);
            return false;
        }
    }

    bool found = false;
    bool in_list = false;
    bool epub = false;
    bool pdf = false;

    while (fgets(line, sizeof(line), fp) != NULL) {
        char *hash = strchr(line, '#');
        if (hash) {
            *hash = '\0';
        }
        if (is_md) {
            char *t = line;
            while (*t == ' ' || *t == '\t') t++;
            if ((strncmp(t, "---", 3) == 0 || strncmp(t, "...", 3) == 0) &&
                (t[3] == '\n' || t[3] == '\r' || t[3] == '\0')) {
                break;
            }
        }
        if (in_list) {
            char *p = line;
            while (*p == ' ' || *p == '\t') p++;
            if (*p == '-' && (p[1] == ' ' || p[1] == '\t')) {
                if (strstr(p, "epub") != NULL) epub = true;
                if (strstr(p, "pdf") != NULL) pdf = true;
                continue;
            }
            if (line[0] != ' ' && line[0] != '\t' && line[0] != '\n' && line[0] != '\r' && line[0] != '\0') {
                in_list = false;
            }
        }
        if (strncmp(line, "formats", 7) == 0) {
            char *p = line + 7;
            while (*p == ' ' || *p == '\t') p++;
            if (*p != ':') {
                continue;
            }
            p++;
            while (*p == ' ' || *p == '\t') p++;
            found = true;
            epub = false;
            pdf = false;
            if (*p == '\0' || *p == '\n' || *p == '\r') {
                in_list = true;
            } else {
                if (strstr(p, "epub") != NULL) epub = true;
                if (strstr(p, "pdf") != NULL) pdf = true;
                in_list = false;
            }
        }
    }

    fclose(fp);
    if (found) {
        *out_epub = epub;
        *out_pdf = pdf;
    }
    return found;
}

static void resolve_target_formats(const char *config_dir, const char *sidecar_yaml,
                                   const char *md_file, bool *want_epub, bool *want_pdf) {
    *want_epub = true;
    *want_pdf = true;

    char global_meta[PATH_MAX];
    int n = snprintf(global_meta, sizeof(global_meta), "%s/metadata.yaml", config_dir);
    if (n > 0 && (size_t)n < sizeof(global_meta)) {
        parse_formats_from_file(global_meta, false, want_epub, want_pdf);
    }
    if (sidecar_yaml && sidecar_yaml[0] != '\0') {
        parse_formats_from_file(sidecar_yaml, false, want_epub, want_pdf);
    }
    if (md_file && md_file[0] != '\0') {
        parse_formats_from_file(md_file, true, want_epub, want_pdf);
    }
}

/* Return newest mtime across all book sources (.md, book*.yaml, .css, .tex) in dir_path. */
static time_t newest_book_mtime(const char *dir_path) {
    DIR *dir = opendir(dir_path);
    if (!dir) {
        return 0;
    }
    time_t newest = 0;
    struct dirent *de;
    while ((de = readdir(dir)) != NULL) {
        if (de->d_name[0] == '.') {
            continue;
        }
        char full[PATH_MAX];
        int n = snprintf(full, sizeof(full), "%s/%s", dir_path, de->d_name);
        if (n < 0 || (size_t)n >= sizeof(full)) {
            continue;
        }
        struct stat st;
        if (lstat(full, &st) != 0) {
            continue;
        }
        if (S_ISDIR(st.st_mode)) {
            time_t sub = newest_book_mtime(full);
            if (sub > newest) {
                newest = sub;
            }
        } else if (S_ISREG(st.st_mode)) {
            if (has_md_suffix(de->d_name) ||
                strcmp(de->d_name, "book.yaml") == 0 ||
                strcmp(de->d_name, "book.pdf.yaml") == 0 ||
                strcmp(de->d_name, "book.epub.yaml") == 0 ||
                has_suffix(de->d_name, ".css") ||
                has_suffix(de->d_name, ".tex") ||
                has_suffix(de->d_name, ".png") ||
                has_suffix(de->d_name, ".jpg") ||
                has_suffix(de->d_name, ".jpeg") ||
                has_suffix(de->d_name, ".svg")) {
                if (st.st_mtime > newest) {
                    newest = st.st_mtime;
                }
            }
        }
    }
    closedir(dir);
    return newest;
}

/* Return newest mtime across all regular files in config_dir (recursively). */
static time_t newest_dir_mtime(const char *dir_path) {
    DIR *dir = opendir(dir_path);
    if (!dir) {
        return 0;
    }
    time_t newest = 0;
    struct dirent *de;
    while ((de = readdir(dir)) != NULL) {
        if (de->d_name[0] == '.') {
            continue;
        }
        char full[PATH_MAX];
        int n = snprintf(full, sizeof(full), "%s/%s", dir_path, de->d_name);
        if (n < 0 || (size_t)n >= sizeof(full)) {
            continue;
        }
        struct stat st;
        if (lstat(full, &st) != 0) {
            continue;
        }
        if (S_ISDIR(st.st_mode)) {
            time_t sub = newest_dir_mtime(full);
            if (sub > newest) {
                newest = sub;
            }
        } else if (S_ISREG(st.st_mode)) {
            if (st.st_mtime > newest) {
                newest = st.st_mtime;
            }
        }
    }
    closedir(dir);
    return newest;
}

/* Return newest mtime of a standalone .md file and any sibling sidecar configs. */
static time_t newest_single_md_mtime(const char *md_path, time_t md_mtime) {
    time_t newest = md_mtime;
    size_t len = strlen(md_path);
    if (len <= 3) {
        return newest;
    }
    size_t stem_len = len - 3;
    const char *suffixes[] = { ".yaml", ".pdf.yaml", ".epub.yaml" };
    for (size_t i = 0; i < sizeof(suffixes) / sizeof(suffixes[0]); ++i) {
        char sc[PATH_MAX];
        int n = snprintf(sc, sizeof(sc), "%.*s%s", (int)stem_len, md_path, suffixes[i]);
        if (n > 0 && (size_t)n < sizeof(sc)) {
            struct stat st;
            if (stat(sc, &st) == 0 && st.st_mtime > newest) {
                newest = st.st_mtime;
            }
        }
    }
    return newest;
}

static int resolve_abs_path(const char *in, char *out, size_t out_size) {
    char tmp[PATH_MAX];
    if (realpath(in, tmp) != NULL) {
        if (strlen(tmp) >= out_size) {
            return -1;
        }
        strcpy(out, tmp);
        return 0;
    }
    if (in[0] == '/') {
        if (strlen(in) >= out_size) {
            return -1;
        }
        strcpy(out, in);
        return 0;
    }
    char cwd[PATH_MAX];
    if (!getcwd(cwd, sizeof(cwd))) {
        return -1;
    }
    int n = snprintf(out, out_size, "%s/%s", cwd, in);
    return (n > 0 && (size_t)n < out_size) ? 0 : -1;
}

static void scan_md_recursive(const char *dir_path, const config_t *cfg,
                              job_queue_t *q, bool force_all, uint64_t now_ms) {
    /* If this subdirectory contains book.yaml, treat the entire subtree as one book. */
    if (strcmp(dir_path, cfg->input_dir) != 0) {
        char book_yaml[PATH_MAX];
        int nb = snprintf(book_yaml, sizeof(book_yaml), "%s/book.yaml", dir_path);
        if (nb > 0 && (size_t)nb < sizeof(book_yaml) && access(book_yaml, F_OK) == 0) {
            bool needs_render = force_all;
            if (!needs_render) {
                size_t root_len = strlen(cfg->input_dir);
                const char *rel_dir = dir_path;
                if (strncmp(dir_path, cfg->input_dir, root_len) == 0 && dir_path[root_len] == '/') {
                    rel_dir = dir_path + root_len + 1;
                }
                char custom_out[256];
                char rel_stem[PATH_MAX];
                if (read_book_output_name(book_yaml, custom_out, sizeof(custom_out))) {
                    const char *last_slash = strrchr(rel_dir, '/');
                    if (last_slash) {
                        snprintf(rel_stem, sizeof(rel_stem), "%.*s/%s",
                                 (int)(last_slash - rel_dir), rel_dir, custom_out);
                    } else {
                        snprintf(rel_stem, sizeof(rel_stem), "%s", custom_out);
                    }
                } else {
                    snprintf(rel_stem, sizeof(rel_stem), "%s", rel_dir);
                }

                char epub_path[PATH_MAX];
                char pdf_path[PATH_MAX];
                int ne = snprintf(epub_path, sizeof(epub_path), "%s/%s.epub",
                                  cfg->output_dir, rel_stem);
                int np = snprintf(pdf_path, sizeof(pdf_path), "%s/%s.pdf",
                                  cfg->output_dir, rel_stem);
                if (ne > 0 && (size_t)ne < sizeof(epub_path) &&
                    np > 0 && (size_t)np < sizeof(pdf_path)) {
                    time_t newest = newest_book_mtime(dir_path);
                    time_t cfg_mtime = newest_dir_mtime(cfg->config_dir);
                    if (cfg_mtime > newest) {
                        newest = cfg_mtime;
                    }
                    bool want_epub = true, want_pdf = true;
                    resolve_target_formats(cfg->config_dir, book_yaml, NULL, &want_epub, &want_pdf);
                    struct stat st_epub, st_pdf;
                    if ((want_epub && (stat(epub_path, &st_epub) != 0 || st_epub.st_mtime < newest)) ||
                        (want_pdf && (stat(pdf_path, &st_pdf) != 0 || st_pdf.st_mtime < newest))) {
                        needs_render = true;
                    }
                }
            }
            if (needs_render) {
                queue_schedule(q, book_yaml, now_ms, force_all ? cfg->debounce_ms : 0);
            }
            return;
        }
    }

    DIR *dir = opendir(dir_path);
    if (!dir) {
        return;
    }

    struct dirent *de;
    while ((de = readdir(dir)) != NULL) {
        if (de->d_name[0] == '.') {
            continue;
        }

        char full[PATH_MAX];
        int n = snprintf(full, sizeof(full), "%s/%s", dir_path, de->d_name);
        if (n < 0 || (size_t)n >= sizeof(full)) {
            continue;
        }

        struct stat st;
        if (lstat(full, &st) != 0) {
            continue;
        }

        if (S_ISDIR(st.st_mode)) {
            scan_md_recursive(full, cfg, q, force_all, now_ms);
        } else if (S_ISREG(st.st_mode) && has_md_suffix(de->d_name)) {
            bool needs_render = force_all;
            if (!needs_render) {
                size_t root_len = strlen(cfg->input_dir);
                const char *rel = full;
                if (strncmp(full, cfg->input_dir, root_len) == 0 && full[root_len] == '/') {
                    rel = full + root_len + 1;
                }
                size_t stem_len = strlen(rel) - 3;
                char epub_path[PATH_MAX];
                char pdf_path[PATH_MAX];
                int ne = snprintf(epub_path, sizeof(epub_path), "%s/%.*s.epub",
                                  cfg->output_dir, (int)stem_len, rel);
                int np = snprintf(pdf_path, sizeof(pdf_path), "%s/%.*s.pdf",
                                  cfg->output_dir, (int)stem_len, rel);
                if (ne < 0 || (size_t)ne >= sizeof(epub_path) ||
                    np < 0 || (size_t)np >= sizeof(pdf_path)) {
                    continue;
                }

                time_t newest = newest_single_md_mtime(full, st.st_mtime);
                time_t cfg_mtime = newest_dir_mtime(cfg->config_dir);
                if (cfg_mtime > newest) {
                    newest = cfg_mtime;
                }
                char sidecar_yaml[PATH_MAX];
                sidecar_yaml[0] = '\0';
                size_t full_len = strlen(full);
                if (full_len > 3) {
                    snprintf(sidecar_yaml, sizeof(sidecar_yaml), "%.*s.yaml",
                             (int)(full_len - 3), full);
                }
                bool want_epub = true, want_pdf = true;
                resolve_target_formats(cfg->config_dir, sidecar_yaml, full, &want_epub, &want_pdf);
                struct stat st_epub, st_pdf;
                if ((want_epub && (stat(epub_path, &st_epub) != 0 || st_epub.st_mtime < newest)) ||
                    (want_pdf && (stat(pdf_path, &st_pdf) != 0 || st_pdf.st_mtime < newest))) {
                    needs_render = true;
                }
            }

            if (needs_render) {
                queue_schedule(q, full, now_ms, force_all ? cfg->debounce_ms : 0);
            }
        }
    }

    closedir(dir);
}

static void on_watch_event(watch_event_kind_t kind, const char *path, void *userdata) {
    app_ctx_t *ctx = (app_ctx_t *)userdata;
    uint64_t now = monotonic_ms();

    if (kind == EVENT_CONFIG_CHANGED) {
        log_msg("INFO", "Config changed (%s), scheduling re-render of all Markdown files and books", path);
        scan_md_recursive(ctx->cfg->input_dir, ctx->cfg, ctx->queue, true, now);
    } else if (kind == EVENT_DIR_ADDED) {
        char book_yaml[PATH_MAX];
        if (find_book_manifest(path, ctx->cfg->input_dir, book_yaml, sizeof(book_yaml))) {
            log_msg("INFO", "Book subdirectory added (%s), scheduling book render", path);
            queue_schedule(ctx->queue, book_yaml, now, ctx->cfg->debounce_ms);
        } else {
            log_msg("INFO", "Directory added, scanning: %s", path);
            scan_md_recursive(path, ctx->cfg, ctx->queue, false, now);
        }
    } else if (kind == EVENT_MD_REMOVED) {
        char book_yaml[PATH_MAX];
        if (find_book_manifest(path, ctx->cfg->input_dir, book_yaml, sizeof(book_yaml))) {
            log_msg("INFO", "Book chapter removed (%s), scheduling book render", path);
            queue_schedule(ctx->queue, book_yaml, now, ctx->cfg->debounce_ms);
        }
    } else if (kind == EVENT_MD_CHANGED) {
        char book_yaml[PATH_MAX];
        if (find_book_manifest(path, ctx->cfg->input_dir, book_yaml, sizeof(book_yaml))) {
            log_msg("INFO", "Book file changed (%s), scheduling book render", path);
            queue_schedule(ctx->queue, book_yaml, now, ctx->cfg->debounce_ms);
        } else if (has_md_suffix(path)) {
            log_msg("INFO", "Change detected: %s", path);
            queue_schedule(ctx->queue, path, now, ctx->cfg->debounce_ms);
        }
    }
}

static int spawn_render_job(const config_t *cfg, job_t *job) {
    pid_t pid = fork();
    if (pid < 0) {
        log_msg("ERROR", "fork() failed for %s", job->path);
        return -1;
    }

    if (pid == 0) {
        char *argv[] = {
            (char *)cfg->renderer_path,
            job->path,
            (char *)cfg->input_dir,
            (char *)cfg->output_dir,
            (char *)cfg->config_dir,
            NULL
        };
        execv(cfg->renderer_path, argv);
        fprintf(stderr, "[sidocd] execv('%s') failed: %s\n",
                cfg->renderer_path, strerror(errno));
        _exit(127);
    }

    job->pid = pid;
    log_msg("INFO", "Started background render: %s", job->path);
    return 0;
}

static void reap_children(job_queue_t *q, uint64_t debounce_ms) {
    int status = 0;
    pid_t pid;
    uint64_t now = monotonic_ms();
    while ((pid = waitpid(-1, &status, WNOHANG)) > 0) {
        if (WIFEXITED(status) && WEXITSTATUS(status) == 0) {
            log_msg("INFO", "Render finished successfully", NULL);
        } else {
            fprintf(stderr, "[sidocd] [ERROR] Render worker (pid %d) exited with status %d\n",
                    (int)pid, WIFEXITED(status) ? WEXITSTATUS(status) : -1);
            fflush(stderr);
        }
        queue_on_exit(q, pid, now, debounce_ms);
    }
}

static int daemonize_process(const config_t *cfg) {
    pid_t pid = fork();
    if (pid < 0) {
        perror("fork");
        return -1;
    }
    if (pid > 0) {
        _exit(0);
    }

    if (setsid() < 0) {
        perror("setsid");
        return -1;
    }

    pid = fork();
    if (pid < 0) {
        perror("fork (second)");
        return -1;
    }
    if (pid > 0) {
        _exit(0);
    }

    umask(022);
    if (chdir("/") != 0) {
        /* non-fatal */
    }

    int devnull = open("/dev/null", O_RDONLY);
    int logfd = open(cfg->logfile, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (devnull >= 0) {
        dup2(devnull, STDIN_FILENO);
        if (devnull > STDERR_FILENO) {
            close(devnull);
        }
    }
    if (logfd >= 0) {
        dup2(logfd, STDOUT_FILENO);
        dup2(logfd, STDERR_FILENO);
        if (logfd > STDERR_FILENO) {
            close(logfd);
        }
    }

    FILE *pf = fopen(cfg->pidfile, "w");
    if (pf) {
        fprintf(pf, "%ld\n", (long)getpid());
        fclose(pf);
    } else {
        log_msg("WARN", "Could not write pidfile: %s", cfg->pidfile);
    }
    return 0;
}

static void print_usage(const char *prog) {
    fprintf(stderr,
            "Usage: %s [options]\n"
            "  -i, --input <dir>      Markdown source directory (default: ./original)\n"
            "  -o, --output <dir>     Rendered output directory (default: ./rendered)\n"
            "  -c, --config <dir>     Configuration directory (default: ./config)\n"
            "  -r, --renderer <path>  Render executable (default: ./bin/sidoc-render)\n"
            "  -d, --daemon           Run as background Unix daemon\n"
            "  -p, --pidfile <file>   PID file in daemon mode (default: /tmp/sidocd.pid)\n"
            "  -l, --logfile <file>   Log file in daemon mode (default: /tmp/sidocd.log)\n"
            "  -j, --jobs <N>         Max concurrent render jobs (default: 2)\n"
            "      --debounce <ms>    Debounce window in ms (default: 300)\n"
            "      --no-initial       Skip initial scan of outdated files on startup\n"
            "  -v, --version          Show version information\n"
            "  -h, --help             Show this help message\n",
            prog);
}

int main(int argc, char **argv) {
    config_t cfg;
    memset(&cfg, 0, sizeof(cfg));
    strcpy(cfg.input_dir, "original");
    strcpy(cfg.output_dir, "rendered");
    strcpy(cfg.config_dir, "config");
    strcpy(cfg.renderer_path, "bin/sidoc-render");
    strcpy(cfg.pidfile, "/tmp/sidocd.pid");
    strcpy(cfg.logfile, "/tmp/sidocd.log");
    cfg.daemon_mode = false;
    cfg.initial_scan = true;
    cfg.max_jobs = 2;
    cfg.debounce_ms = 300;

    enum { OPT_DEBOUNCE = 1000, OPT_NO_INITIAL };
    static const struct option long_opts[] = {
        { "input",      required_argument, NULL, 'i' },
        { "output",     required_argument, NULL, 'o' },
        { "config",     required_argument, NULL, 'c' },
        { "renderer",   required_argument, NULL, 'r' },
        { "daemon",     no_argument,       NULL, 'd' },
        { "pidfile",    required_argument, NULL, 'p' },
        { "logfile",    required_argument, NULL, 'l' },
        { "jobs",       required_argument, NULL, 'j' },
        { "debounce",   required_argument, NULL, OPT_DEBOUNCE },
        { "no-initial", no_argument,       NULL, OPT_NO_INITIAL },
        { "version",    no_argument,       NULL, 'v' },
        { "help",       no_argument,       NULL, 'h' },
        { NULL, 0, NULL, 0 }
    };

    int opt;
    while ((opt = getopt_long(argc, argv, "i:o:c:r:dp:l:j:vh", long_opts, NULL)) != -1) {
        switch (opt) {
            case 'i': snprintf(cfg.input_dir, sizeof(cfg.input_dir), "%s", optarg); break;
            case 'o': snprintf(cfg.output_dir, sizeof(cfg.output_dir), "%s", optarg); break;
            case 'c': snprintf(cfg.config_dir, sizeof(cfg.config_dir), "%s", optarg); break;
            case 'r': snprintf(cfg.renderer_path, sizeof(cfg.renderer_path), "%s", optarg); break;
            case 'd': cfg.daemon_mode = true; break;
            case 'p': snprintf(cfg.pidfile, sizeof(cfg.pidfile), "%s", optarg); break;
            case 'l': snprintf(cfg.logfile, sizeof(cfg.logfile), "%s", optarg); break;
            case 'j': {
                long v = strtol(optarg, NULL, 10);
                if (v >= 1 && v <= 32) {
                    cfg.max_jobs = (size_t)v;
                }
                break;
            }
            case OPT_DEBOUNCE: {
                long v = strtol(optarg, NULL, 10);
                if (v >= 0 && v <= 60000) {
                    cfg.debounce_ms = (uint64_t)v;
                }
                break;
            }
            case OPT_NO_INITIAL: cfg.initial_scan = false; break;
            case 'v': printf("sidocd %s\n", SIDOC_VERSION); return 0;
            case 'h': print_usage(argv[0]); return 0;
            default:  print_usage(argv[0]); return 2;
        }
    }

    char abs_in[PATH_MAX], abs_out[PATH_MAX], abs_cfg[PATH_MAX], abs_ren[PATH_MAX];
    if (resolve_abs_path(cfg.input_dir, abs_in, sizeof(abs_in)) != 0 ||
        resolve_abs_path(cfg.output_dir, abs_out, sizeof(abs_out)) != 0 ||
        resolve_abs_path(cfg.config_dir, abs_cfg, sizeof(abs_cfg)) != 0 ||
        resolve_abs_path(cfg.renderer_path, abs_ren, sizeof(abs_ren)) != 0) {
        fprintf(stderr, "[sidocd] Failed to resolve paths\n");
        return 1;
    }
    strcpy(cfg.input_dir, abs_in);
    strcpy(cfg.output_dir, abs_out);
    strcpy(cfg.config_dir, abs_cfg);
    strcpy(cfg.renderer_path, abs_ren);

    if (access(cfg.renderer_path, X_OK) != 0) {
        fprintf(stderr, "[sidocd] Renderer not executable: %s\n", cfg.renderer_path);
        return 1;
    }

    mkdir(cfg.input_dir, 0755);
    mkdir(cfg.output_dir, 0755);

    if (cfg.daemon_mode) {
        if (daemonize_process(&cfg) != 0) {
            return 1;
        }
    }

    if (pipe(g_sigpipe) != 0) {
        perror("pipe");
        return 1;
    }
    for (int i = 0; i < 2; ++i) {
        int fl = fcntl(g_sigpipe[i], F_GETFL, 0);
        if (fl >= 0) {
            fcntl(g_sigpipe[i], F_SETFL, fl | O_NONBLOCK);
        }
        fcntl(g_sigpipe[i], F_SETFD, FD_CLOEXEC);
    }

    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = signal_handler;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_RESTART;
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGCHLD, &sa, NULL);

    watcher_t *watcher = watcher_create();
    if (!watcher) {
        return 1;
    }

    if (watcher_add_recursive(watcher, cfg.input_dir, WATCH_INPUT) != 0) {
        log_msg("ERROR", "Failed to watch input directory: %s", cfg.input_dir);
        watcher_destroy(watcher);
        return 1;
    }

    struct stat st_cfg;
    if (stat(cfg.config_dir, &st_cfg) == 0 && S_ISDIR(st_cfg.st_mode)) {
        watcher_add_recursive(watcher, cfg.config_dir, WATCH_CONFIG);
    }

    job_queue_t queue;
    queue_init(&queue);
    app_ctx_t ctx = { .cfg = &cfg, .queue = &queue };

    log_msg("INFO", "sidocd started, watching: %s", cfg.input_dir);
    if (cfg.initial_scan) {
        scan_md_recursive(cfg.input_dir, &cfg, &queue, false, monotonic_ms());
    }

    struct pollfd pfds[2];
    pfds[0].fd = watcher_fd(watcher);
    pfds[0].events = POLLIN;
    pfds[1].fd = g_sigpipe[0];
    pfds[1].events = POLLIN;

    while (!g_stop) {
        uint64_t now = monotonic_ms();
        job_t *ready;
        while ((ready = queue_pop_ready(&queue, now, cfg.max_jobs)) != NULL) {
            if (spawn_render_job(&cfg, ready) != 0) {
                ready->pid = -1;
                ready->state = JOB_PENDING;
                ready->due_ms = now + 2000;
                if (queue.running > 0) {
                    queue.running--;
                }
                break;
            }
        }

        int timeout = queue_next_timeout_ms(&queue, monotonic_ms(), cfg.max_jobs);
        int pr = poll(pfds, 2, timeout);
        if (pr < 0) {
            if (errno == EINTR) {
                continue;
            }
            log_msg("ERROR", "poll() error", NULL);
            break;
        }

        if (pfds[1].revents & POLLIN) {
            char drain[64];
            while (read(g_sigpipe[0], drain, sizeof(drain)) > 0) {
                /* drained */
            }
            reap_children(&queue, cfg.debounce_ms);
        }

        if (pfds[0].revents & POLLIN) {
            watcher_process_events(watcher, on_watch_event, &ctx);
        }
    }

    log_msg("INFO", "sidocd shutting down...", NULL);
    /* Wait briefly for running children to finish cleanly */
    while (queue.running > 0) {
        int status = 0;
        pid_t pid = waitpid(-1, &status, 0);
        if (pid <= 0) {
            break;
        }
        queue_on_exit(&queue, pid, monotonic_ms(), cfg.debounce_ms);
    }

    queue_destroy(&queue);
    watcher_destroy(watcher);
    close(g_sigpipe[0]);
    close(g_sigpipe[1]);

    if (cfg.daemon_mode) {
        unlink(cfg.pidfile);
    }
    return 0;
}

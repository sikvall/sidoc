VERSION := $(strip $(shell cat VERSION 2>/dev/null || echo 0.1.0))

CC      := gcc
CFLAGS  := -std=c11 -O2 -Wall -Wextra -Wpedantic -Werror -D_POSIX_C_SOURCE=200809L -DSIDOC_VERSION=\"$(VERSION)\"
LDFLAGS :=

SRCS    := src/sidocd.c src/watcher.c src/queue.c
OBJS    := $(SRCS:.c=.o)

DAEMON  := bin/sidocd
RENDER  := bin/sidoc-render

.PHONY: all dirs clean test

all: dirs $(DAEMON) $(RENDER)

dirs:
	@mkdir -p bin original rendered

$(DAEMON): $(OBJS) | dirs
	$(CC) $(CFLAGS) $(OBJS) -o $@ $(LDFLAGS)

src/%.o: src/%.c
	$(CC) $(CFLAGS) -c $< -o $@

src/sidocd.o: src/sidocd.c src/watcher.h src/queue.h VERSION
src/watcher.o: src/watcher.c src/watcher.h
src/queue.o: src/queue.c src/queue.h

$(RENDER): src/render.sh | dirs
	cp src/render.sh $(RENDER)
	chmod +x $(RENDER) src/render.sh src/mathml2tex.py src/render_math.py src/render_diagram.py

test: all
	@bash tests/run_tests.sh

clean:
	rm -f $(OBJS) $(DAEMON) $(RENDER)
	rm -rf .cache

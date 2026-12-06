ifeq ($(origin CC),default)
CC      := gcc
endif
CFLAGS  := -std=c17 -Wall -Wextra -Werror -Isrc
ASAN    := -fsanitize=address,undefined -g -fno-omit-frame-pointer

COMMON  := src/log.c src/store/ring.c src/store/crc32.c
HEADERS := src/log.h src/store/ring.h src/store/crc32.h
PROGS   := light moisture ringdump

light_SRC    := src/light_main.c
moisture_SRC := src/moisture_main.c
ringdump_SRC := tools/ringdump.c

.PHONY: all asan test memcheck soakcheck clean
.SECONDEXPANSION:

all: $(addprefix build/,$(PROGS))

asan: $(addprefix build/asan/,$(PROGS))

build/%: $$($$*_SRC) $(COMMON) $(HEADERS) | build
	$(CC) $(CFLAGS) -o $@ $($*_SRC) $(COMMON)

build/asan/%: $$($$*_SRC) $(COMMON) $(HEADERS) | build/asan
	$(CC) $(CFLAGS) $(ASAN) -o $@ $($*_SRC) $(COMMON)

build build/asan:
	mkdir -p $@

test: all
	sh tools/test_restart.sh

memcheck: all
	sh tools/memcheck.sh

soakcheck:
	@test -n "$(SOAK)" || { echo "usage: make soakcheck SOAK=soak/<dir>"; exit 2; }
	sh tools/soakcheck.sh "$(SOAK)"

clean:
	rm -rf build

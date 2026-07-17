UNAME_S := $(shell uname -s)

TARGET = html2pdf

LINUX_CC ?= gcc
LINUX_CFLAGS = -Wall -Wextra -std=c99 -Isrc `pkg-config --cflags webkit2gtk-4.1 gtk+-3.0`
LINUX_LDFLAGS = `pkg-config --libs webkit2gtk-4.1 gtk+-3.0`
LINUX_SRCS = $(wildcard src/**/*.c src/*.c)
LINUX_OBJS = $(LINUX_SRCS:.c=.o)

SWIFTC ?= swiftc
MACOS_SRC = src/macos/html2pdf.swift
MACOS_FRAMEWORKS = -framework AppKit -framework WebKit

ifeq ($(UNAME_S),Darwin)
DEFAULT_TARGET = macos
else
DEFAULT_TARGET = linux
endif

all: $(DEFAULT_TARGET)

check-linux-deps:
	@pkg-config --exists webkit2gtk-4.1 gtk+-3.0
	@pkg-config --atleast-version=2.40 webkit2gtk-4.1 || (echo "webkit2gtk-4.1 >= 2.40 is required for JavaScript readiness polling" >&2; exit 1)
	@echo "webkit2gtk-4.1 $$(pkg-config --modversion webkit2gtk-4.1)"
	@echo "gtk+-3.0 $$(pkg-config --modversion gtk+-3.0)"

linux: $(TARGET)

macos: $(MACOS_SRC)
	$(SWIFTC) $(MACOS_SRC) $(MACOS_FRAMEWORKS) -o $(TARGET)

$(TARGET): $(LINUX_OBJS)
	$(LINUX_CC) -o $(TARGET) $(LINUX_OBJS) $(LINUX_LDFLAGS)

%.o: %.c
	$(LINUX_CC) $(LINUX_CFLAGS) -c $< -o $@

macos-arm64: $(MACOS_SRC)
	$(SWIFTC) $(MACOS_SRC) $(MACOS_FRAMEWORKS) -target arm64-apple-macos13 -o html2pdf-macos-arm64

macos-x86_64: $(MACOS_SRC)
	$(SWIFTC) $(MACOS_SRC) $(MACOS_FRAMEWORKS) -target x86_64-apple-macos13 -o html2pdf-macos-x86_64

macos-universal: macos-arm64 macos-x86_64
	lipo -create -output html2pdf-macos-universal html2pdf-macos-arm64 html2pdf-macos-x86_64

smoke-macos:
	@if [ "$(UNAME_S)" != "Darwin" ]; then \
		echo "Skipping macOS smoke tests on $(UNAME_S)"; \
	else \
		scripts/smoke-macos.sh; \
	fi

test-binary:
	scripts/test-binary.sh

clean:
	rm -f $(LINUX_OBJS) $(TARGET) html2pdf-macos-arm64 html2pdf-macos-x86_64 html2pdf-macos-universal

rebuild: clean all

run: all
	./$(TARGET)

.PHONY: all check-linux-deps linux macos macos-arm64 macos-x86_64 macos-universal smoke-macos test-binary clean rebuild run

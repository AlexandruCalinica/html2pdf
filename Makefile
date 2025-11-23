# Compiler and flags
CC = gcc
CFLAGS = -Wall -Wextra -std=c99 -Isrc `pkg-config --cflags webkit2gtk-4.1 gtk+-3.0`
LDFLAGS = `pkg-config --libs webkit2gtk-4.1 gtk+-3.0`

# Target executable name
TARGET = html2pdf

# Source files
SRCS = $(wildcard src/**/*.c src/*.c)

# Object files
OBJS = $(SRCS:.c=.o)

# Default target
all: $(TARGET)

# Build the executable
$(TARGET): $(OBJS)
	$(CC) -o $(TARGET) $(OBJS) $(LDFLAGS)

# Compile source files to object files
%.o: %.c
	$(CC) $(CFLAGS) -c $< -o $@

# Clean build artifacts
clean:
	rm -f $(OBJS) $(TARGET)

# Rebuild everything
rebuild: clean all

# Run the program
run: $(TARGET)
	./$(TARGET)

.PHONY: all clean rebuild run

#include "CWinch.h"
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>

// Darwin declares shm_open as variadic, so Swift needs a fixed-signature wrapper.
int winch_open_shared_memory(const char *name) {
    return shm_open(name, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR);
}

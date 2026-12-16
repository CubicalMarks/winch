#include "CWinch.h"
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>

// Darwin declares shm_open as variadic, so Swift needs a fixed-signature wrapper.
int winch_open_shared_memory(const char *name, int flags) {
    return shm_open(name, flags, S_IRUSR | S_IWUSR);
}

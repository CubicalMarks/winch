#ifndef CWINCH_H
#define CWINCH_H

// CGEvent user data for Mission Control shortcuts sent by winch.
#define WINCH_DESKTOP_SHORTCUT 0x574E4348

int winch_open_shared_memory(const char *name, int flags);

#endif

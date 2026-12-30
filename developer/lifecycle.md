# Winch lifecycle notes

## Shared memory and previews (#72)

Commands open POSIX shared memory by prefix, effective UID and macOS security session ID. Creation requests mode `0600`. Before mapping, Winch checks the owner and rejects group or other access. Winch resolves per-user lock paths independently of `TMPDIR`.

| Prefix | Contents | Lock |
| --- | --- | --- |
| `winch1` | 50 frame changes, 32 recent windows, up to 50 snap cycles, focus traversal and preview prompt state | Window |
| `winchalias1` | Alias to window identity | Window |
| `winchzen1` | Zen restore checkpoints, initially imported from legacy history if present | Window |
| `winchsp1` | Previous Space ID per display | Space |
| `winchp2` | 64 JPEG slots of up to 256 KiB each, plus headers | Switcher |

The first four regions each use 32,780 bytes before page rounding. A writer fills the inactive 16 KiB JSON slot before publishing its index. An oversized save leaves the previous record intact. Window history drops older snap progress first. Unreadable history starts empty, while alias and Zen reads report errors to avoid silently replacing state.

The preview cache imports valid entries from the 24-slot `winchp1` region as provisional, then unlinks that legacy name. A slot's length stays zero during replacement. Readers match PID, process launch time and window ID. These checks cannot distinguish reuse of a window ID within the same running app. On opening, the picker skips fresh visible captures less than two seconds old. Old, hidden and off-screen previews can survive until replacement or oldest-first eviction. An incomplete window list is a poor reason to discard them.

Screen Recording preflight gates preview sessions. Icon and list modes, disabled previews and denied access skip the cache. None erase prior captures. A same-user process with the name can read them. Normal replacement clears the previous payload, but interrupted writes can leave unpublished bytes. Unmapping, unlinking and uninstalling provide no secure erasure guarantee.

On arm64 macOS 26.5.2 with 16 KiB pages, a temporary cache mapped 16,793,600 bytes after rounding. Mach region counters showed 64 resident, dirty pages (1 MiB) after the empty header scan and 320 (5 MiB) after 64 synthetic 64 KiB payloads. A second process observed those 320 pages after the writer exited, before reading any entries. Unlinking blocked new opens while the existing mapping remained readable. These are region counts, excluding decoded images and other process memory.

Process exit releases the mapping. The named object survives process exit. Different session IDs select different names, so obsolete regions can accumulate until removal or reboot. Uninstall leaves them alone because other copies may still use them. Logout, simultaneous logins, reboot and live permission revocation were not exercised in this probe.

## Command ordering (#77)

- The listener serializes launches of `/bin/sh -c` with empty stdin. Commands can overlap. Window operations normally fail fast on contention. Some repeat paths skip busy work or wait briefly.
- A window command may take the Space lock while holding the window lock. Space navigation uses independent history and never needs the window lock. Wait up to two seconds for a previous transition, then report contention. Resolve the destination under the lock so consecutive presses see the new Space.
- The switcher holds its own lock through focus handoff. Held repeats retry for up to two seconds. Each datagram carries a modifier and direction. Other launches without a hold modifier return immediately on contention. Only the matching modifier advances the picker. A new held picker removes any stale socket before binding.
- On release the picker stops accepting repeats, drains queued steps and commits once. Cancellation discards remaining steps. Preview work stops before handoff. The switcher releases the Space lock before trying to record focus history (50 ms budget). After unlocking the picker, it allows up to one second for submitted captures to finish.

## Native results (#74)

- A CLI close or quit requests an action. Save prompts and cancellation remain possible. A close-button press can time out while the app handles it. The picker waits for confirmation before removing a card. An unsupported or failed AX window-list read cannot establish that a window closed. For an unlisted window, check the exact element for invalidation.
- Direct focus checks the focused element or ID, with a frontmost visible window fallback when focus metadata is missing. A different owner or launch time invalidates an identity. A transient lookup failure can leave it in history for retry.
- Apps can constrain geometry and settle asynchronously. Frame history records observed changes. Space transfers check membership separately from arrival, so a confirmed move can remain undoable after a failed handoff. Timeouts bound polling and lock waits. Individual native calls can still stall.

Private dependencies include `_AXUIElementGetWindow` (linked), the optional AppKit remote-token lookup for inactive windows, SkyLight Space and ordering queries, its Objective-C window transfer operation, Dock swipe event fields and optional snapshot corner queries. See `AccessibleWindow.swift`, `Spaces.swift` and `WindowSnapshot.swift`. Missing symbols can disable individual paths. Symbol presence alone cannot verify ABI or gesture compatibility.

## Shortcut files (#75)

The editor keeps raw lines, line endings and disabled bindings so users can repair files. It offers structured actions only for commands it can reproduce. Saving validates the complete file with the listener parser and shell syntax checker. The GUI claims one message port per resolved path. Comparing the symlink destination and original bytes detects external edits before atomic replacement. An unrelated writer can still race the final check and rename.

Explicit `-config` wins. Direct listeners use their own XDG environment. Editors default to the installed agent's file when present. Agent validation resolves a relative config against its working directory and uses the job's XDG settings for discovery. Editing can target another installation. Reload requires the matching executable and validates the bindings first. Active and paused listeners confirm the change in place. Older or unavailable listeners fall back to a restart. A restart request alone does not establish readiness.

## Bundle replacement (#76)

The terminal installer and in-app updater stage beside the destination so renames stay on one volume. After archive and signature checks, creating the private sibling directory `.Winch.app.winch-update` reserves the destination through preflight, replacement and setup. Another installer must fail without touching it. The updater rechecks the installed version under that reservation.

On setup failure or a caught interruption during replacement, restore the previous bundle and try to reload its loaded listener. A fresh install has no previous bundle to restore. This transaction covers the app bundle only. Interactive choices, links and changes to files outside the bundle can persist. Finder moves and unrelated writers do not take this reservation.

After a hard kill or power loss, check for a running installer before touching the directory. If the destination is missing, recover the saved `Winch.app` inside it. If both copies exist, verify them before choosing which to keep. Preserve any backup until the selected app works. Remove the empty reservation directory before retrying.

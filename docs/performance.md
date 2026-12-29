# Winch performance baseline

Run from the repository root on macOS with the Swift toolchain and Python 3.9+.
The default run works in CI. It checks Accessibility without prompting and
doesn't open windows or change focus.

```sh
make build
/usr/bin/python3 scripts/benchmark.py -n 50
```

## Desktop run

Use a test login with Accessibility and Screen Recording already granted to the
launching terminal. Leave the keyboard and mouse alone until the run finishes.
The benchmark opens temporary AppKit windows, changes focus, moves and snaps
those windows and opens the real switcher repeatedly. It updates normal Winch
history and preview caches. The temporary app exits when the driver closes.

```sh
/usr/bin/python3 scripts/benchmark.py --desktop 2 -n 20
/usr/bin/python3 scripts/benchmark.py --desktop 16 -n 20
```

Each case discards one warm-up, then runs serially with no delay between CLI
calls. Each call starts a new process. Timings include process launch and exit,
with output discarded. The driver reports median and nearest-rank p95. CPU is
user plus system time and RSS is peak resident memory from macOS `wait4`,
both for the measured child only. The driver and fixture are excluded.

The desktop run verifies window IDs against the fixture PID. It alternates
focus between two windows, moves one left and right by 10 points and snaps it
to alternating halves. Undo follows a separate, untimed move. No smooth
animation or physical key repeat is involved.

## Switcher milestones

The driver launches `winch-switch` with its default appearance and reads
`WINCH_SWITCH_DISCOVERY_TIMING=1` and `WINCH_PREVIEW_TIMING=1` events on stderr.
Cold runs use `WINCH_PREVIEW_TIMING=cold` to skip preview cache reads while
allowing normal writes. Warm runs follow with reads enabled. This isolates
preview reuse. Filesystem and OS caches stay warm throughout.

- **Discovery** ends when the initial candidate list is ready.
- **Panel** ends after AppKit orders the panel and requests keyboard focus.
- **Preview** ends when at least one visible card has an image in the model
  and the panel has been ordered. A cached image counts. These three times
  start before launch and include event delivery to the driver. They do not
  measure physical screen presentation.
- **Tab** starts one second after panel ordering. It measures the round trip
  through the fixture, a PID-targeted Tab event and the selection handler.
- **Escape to exit** includes the same input path, dismissal and capture drain.
  CPU and RSS cover the entire invocation including the one-second dwell.

For comparisons use the same machine, OS, permissions, display scale, active
Spaces and app mix. Match the listed window count and visible card count.
Repeat a surprising result on both revisions before investigating it. With 20
samples the p95 is the second slowest observation. These are local reference
values, not CI limits.

## Local results

Release build from `e4f2353` plus the timing hooks in this change, Apple M5,
32 GiB, macOS 26.5.2 (25F84), one display with 1800 × 1130 usable points.
Accessibility and Screen Recording were available. The optional listener
was running with 48 bindings. Commands ran directly from the driver.

The desktop started with 11 listed windows across three apps. The two workloads add 2 or 16
plain, overlapping windows from one app on the current desktop. This varies
the number of windows without adding more processes between workloads.
The driver waits 300 ms between launches for focus to settle. It reports
switcher exits before Tab separately and excludes them from the distribution.
A missing preview after Tab fails the run.

Values are **median / p95**. Startup uses 50 trials and desktop cases use 20.

| CLI | Windows | Wall ms | CPU ms | Peak RSS MiB |
|---|---:|---:|---:|---:|
| `-version` | 11 | 7.2 / 7.8 | 5.6 / 6.2 | 8.9 / 8.9 |
| `-help` | 11 | 6.2 / 7.3 | 4.8 / 5.7 | 8.9 / 8.9 |
| `-check-accessibility` | 11 | 25.4 / 26.8 | 8.1 / 8.8 | 10.5 / 10.6 |
| `list` | 13 | 206.0 / 221.6 | 17.8 / 19.4 | 13.7 / 13.7 |
| `find -pid` | 13 | 131.0 / 142.1 | 17.2 / 18.5 | 13.7 / 13.7 |
| `focus -id` | 13 | 136.2 / 161.1 | 33.5 / 38.9 | 26.5 / 26.6 |
| `id` | 13 | 54.3 / 63.6 | 10.8 / 13.1 | 11.5 / 11.6 |
| `inspect -id` | 13 | 113.0 / 126.6 | 18.1 / 20.4 | 13.9 / 13.9 |
| `move` | 13 | 122.5 / 133.1 | 22.8 / 24.8 | 18.0 / 18.1 |
| `snap` | 13 | 123.8 / 135.6 | 23.3 / 24.8 | 18.2 / 18.2 |
| `undo` | 13 | 114.7 / 123.9 | 16.6 / 17.9 | 14.3 / 14.4 |
| `list` | 27 | 221.5 / 232.7 | 20.8 / 21.8 | 13.7 / 13.7 |
| `find -pid` | 27 | 134.5 / 147.7 | 18.1 / 19.6 | 13.6 / 13.7 |
| `focus -id` | 27 | 149.5 / 200.4 | 36.3 / 40.5 | 26.6 / 26.7 |
| `id` | 27 | 56.1 / 71.5 | 11.0 / 12.7 | 11.6 / 11.7 |
| `inspect -id` | 27 | 115.5 / 125.4 | 18.3 / 19.7 | 13.9 / 13.9 |
| `move` | 27 | 128.4 / 139.4 | 23.4 / 24.9 | 18.1 / 18.1 |
| `snap` | 27 | 124.8 / 134.8 | 23.8 / 24.8 | 18.2 / 18.3 |
| `undo` | 27 | 117.0 / 129.5 | 16.1 / 18.3 | 14.4 / 14.4 |

| Switcher | 13 cold | 13 warm | 27 cold | 27 warm |
|---|---:|---:|---:|---:|
| Discovery ms | 129.0 / 158.3 | 128.0 / 144.0 | 130.4 / 160.7 | 126.1 / 136.1 |
| Panel ms | 208.7 / 235.8 | 209.2 / 234.4 | 211.2 / 234.6 | 213.9 / 235.4 |
| Visible cards | 13.0 / 13.0 | 13.0 / 13.0 | 27.0 / 27.0 | 27.0 / 27.0 |
| Previews at open | 0.0 / 0.0 | 13.0 / 13.0 | 0.0 / 0.0 | 27.0 / 27.0 |
| First preview ms | 425.4 / 497.6 | 209.2 / 234.4 | 440.2 / 463.2 | 213.9 / 235.4 |
| Tab ms | 1.9 / 6.0 | 1.8 / 4.2 | 3.4 / 8.6 | 1.7 / 5.7 |
| Escape to exit ms | 20.0 / 22.9 | 19.1 / 22.0 | 81.3 / 101.3 | 21.7 / 34.2 |
| CPU ms | 371.2 / 424.1 | 271.9 / 304.0 | 523.3 / 650.2 | 381.6 / 456.6 |
| Peak RSS MiB | 85.8 / 88.3 | 81.7 / 84.2 | 97.0 / 100.0 | 91.6 / 98.0 |

One of 20 cold launches with 27 windows exited after publishing a preview
and before the Tab acknowledgement. That column uses 19 completed samples,
so its p95 is the maximum. All other columns had 20 completions. Earlier
trial runs also saw early exits. The timings alone don't identify the cause.

### Resident and shared memory

Sample the existing listener before and after a quiet interval and again
after the desktop workload. Check that the PID stays the same.

```sh
ps -o pid=,rss=,time=,comm= -p "$(cat ~/.local/state/winch/listener.pid)"
```

The listener held 12,576 KiB RSS at each reading. Its cumulative CPU time
stayed at 0.16 s across 10 idle seconds and reached 0.19 s by the end of
testing, including retries. The script bypasses shortcut dispatch, so this
doesn't measure a busy listener.

The shared preview cache allows 64 × 256 KiB of image data plus headers.
Window history, Space history, aliases and Zen state each allow two 16 KiB
slots plus bookkeeping. These are mapping capacities. Resident pages can
already appear in process RSS, so don't add the capacities to the table.

### Reading the results

On this desktop the median panel time stayed within 6 ms across all four
cases. Cached previews were available at panel ordering in the median run.
With 27 windows the cold Escape-to-exit median rose to 81 ms versus 22 ms
warm. This includes outstanding capture work after dismissal. Measure that
drain separately before drawing conclusions about perceived responsiveness.

This run didn't exercise multiple displays, unresponsive apps, keyboard
auto-repeat or the cost of activating a selection in another app.

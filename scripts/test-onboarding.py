"""Run the piped installer with a real controlling terminal and isolated settings."""

import os
from pathlib import Path
import plistlib
import pty
import subprocess
import select
import signal
import shutil
import sys

stage = Path(sys.argv[1])
home = stage / "fresh home"
home.mkdir()
profile = home / ".zshrc"
config = home / ".config/winch/hotkeys.conf"
agent = home / "Library/LaunchAgents/io.github.cubicalmarks.winch-hotkey.plist"
os.environ.update(HOME=str(home), SHELL="/bin/zsh")
for key in ("ZDOTDIR", "XDG_CONFIG_HOME", "XDG_CONFIG_DIRS", "XDG_STATE_HOME"):
    os.environ.pop(key, None)

for name, body in {
    # Fake launchctl advances on each poll, so retries need no wall-clock delay.
    "sleep": 'test "$1" = 1',
    "sw_vers": 'echo "${test_macos:-27.3}"',
    "test-editor": 'test -t 0 && printf "%s\\n" "$@" > "$HOME/edited"',
    "open": 'printf "%s\\n" "$@" > "$HOME/opened"\ntest ! -f "$HOME/fail-open"',
    "launchctl": """echo "$@" >> "$HOME/launchctl"
marker="$HOME/.local/state/winch/listener.pid"
case "$1" in
    bootstrap)
        if [ -f "$HOME/fail-bootstrap" ]; then unlink "$HOME/fail-bootstrap"; exit 1; fi
        cp "$3" "$HOME/registered.plist"
        touch "$HOME/loaded"; echo 2147483646 > "$marker"
        if [ -f "$HOME/await-access" ]; then echo "2147483646 waiting-permission" > "$marker"; fi ;;
    bootout) test ! -f "$HOME/fail-bootout" && unlink "$HOME/loaded" ;;
    list)
        test -f "$HOME/loaded" || exit 0
        if [ -f "$HOME/delayed" ]; then
            if [ -f "$HOME/twice" ]; then echo 2147483646 > "$marker"; fi
            if [ -f "$HOME/checked" ]; then touch "$HOME/twice"; fi
            touch "$HOME/checked"
        fi
        pid=2147483646
        if [ -f "$HOME/stopped" ]; then pid=-; fi
        echo "$pid 0 io.github.cubicalmarks.winch-hotkey" ;;
    print|kickstart)
        if [ "$2" = -k ] && [ -f "$HOME/fail-restart" ] && [ -f "$HOME/opened" ]; then exit 1; fi
        if [ "$2" = -k ] && [ -f "$HOME/await-access" ]; then echo 2147483646 > "$marker"; fi
        if [ -f "$HOME/stopped" ]; then
            if [ "$1" = kickstart ]; then
                unlink "$HOME/stopped"
                echo 2147483646 > "$marker"
            fi
            exit 0
        fi
        test -f "$HOME/loaded" ;;
    *) exit 1 ;;
esac""",
}.items():
    stub = stage / name
    stub.write_text("#!/bin/sh\n" + body + "\n")
    stub.chmod(0o755)


def install(mode="", answers=None, finder=False, manager=None):
    pid, fd = pty.fork()
    if pid == 0:
        os.environ["TERM"] = "xterm-256color"
        if manager is not None:
            os.execl(manager, "winch-manage")
        if finder:
            os.execl("/bin/sh", "sh", str(bundle / "Contents/Resources/Setup.command"))
        os.execl("/bin/sh", "sh", "-c", "cat install.sh | /bin/sh -s -- " + mode)
    transcript = b""
    pending = b""
    try:
        while True:
            if not select.select([fd], [], [], 10)[0]:
                raise RuntimeError("Installer stalled")
            try:
                chunk = os.read(fd, 4096)
            except OSError:
                break
            if not chunk:
                break
            transcript += chunk
            pending += chunk
            if finder and b"  winch -help" in pending:
                os.write(fd, b"command -v winch; winch -help; exit\n")
                pending = b""
            if pending.endswith((b"[Y/n] ", b"[y/N] ", b"Choose an option: ")):
                prompt = pending.splitlines()[-1].decode()
                if answers is None:
                    raise RuntimeError("Unexpected prompt")
                answer = next(value for key, value in answers.items() if key in prompt)
                if not isinstance(answer, str):
                    answer = next(answer)
                os.write(fd, (answer + "\n").encode())
                pending = b""
    except BaseException:
        print(transcript.decode())
        os.kill(pid, signal.SIGKILL)
        raise
    finally:
        os.close(fd)
        _, status = os.waitpid(pid, 0)
    assert status == 0, transcript.decode()
    assert transcript.count(b"\x1b[H\x1b[2J") == int(finder), transcript.decode()
    return transcript.decode()


log = install(answers={"Link winch": "n", "Create these": "n"})
version = (Path(__file__).resolve().parents[1] / "VERSION").read_text().strip()
assert f"Winch {version}  ·  Command-line window manager for macOS" in log
assert "Try a command" not in log
assert not (home / ".local/bin").exists()
assert not profile.exists() and not config.exists()
assert not (home / ".config/winch/winch.conf").exists()
assert not (home / "opened").exists()
install()
assert not (home / ".local/bin").exists()
# Preflight must reject a second copy before a fresh system install moves it into place.
setup = home / "Applications/Winch.app/Contents/Resources/Setup.command"
duplicate = subprocess.run(
    ["/bin/sh", setup, "development", "--preflight", "/Applications/Winch.app/Contents/MacOS"],
    capture_output=True, text=True, timeout=10)
assert duplicate.returncode != 0 and "already have Winch in ~/Applications" in duplicate.stdout, duplicate

# Keeping a single existing command does not opt into the other links.
commands = home / ".local/bin"
commands.mkdir(parents=True)
(commands / "winch").symlink_to(home / "Applications/Winch.app/Contents/MacOS/winch")
install("--setup", {"Link winch": "n", "Create these": "n"})
install()
assert list(commands.iterdir()) == [commands / "winch"]
assert not (home / ".local/share/man/man1/winch.1").is_symlink()
assert not (home / ".local/share/zsh/site-functions/_winch").is_symlink()
install("--setup", {"Link winch": "", "Add ~/.local": "", "Enable Tab": "", "Create these": "n"})
assert not profile.exists()
log = install("--setup", {"Add ~/.local": "y", "Enable Tab": "y",
                          "Create these": "", "Start winch": "y"})
assert 'export PATH="$PATH:$HOME/.local/bin"' in profile.read_text().splitlines(), log
# Verify registration both with a fresh shell and with completion already initialized.
for init in ("", "autoload -Uz compinit && compinit -D && compdef _custom winch"):
    subprocess.run(["/bin/zsh", "-fc", init + """
        expected=${_comps[winch]:-_winch}
        previous=($fpath)
        source "$HOME/.zshrc"
        [[ $fpath[1] == $previous[1] && $fpath[-1] == "$HOME/.local/share/zsh/site-functions" ]] || exit 1
        [[ ${_comps[winch]} == $expected ]] || exit 1
        for tool in winch-hotkey winch-switch; do
            [[ ${_comps[$tool]} == _winch ]] || exit 1
        done
        autoload +X _winch
    """], check=True)
assert config.read_bytes() == (Path(__file__).resolve().parents[1] / "docs/examples/hotkeys.conf").read_bytes()
bindings = [line.split(":")[0].strip() for line in config.read_text().splitlines()
            if line.strip() and not line.startswith("#")]
assert f"{len(bindings)} bindings" in log and "cmd - tab" in bindings, log
assert "overrides macOS tiling" in log
assert "⇧ ⌘ Tab" in log and "⇧ ⌥ Tab" in log and "Cycle backwards" in log
assert "⌃ ⌘ Return" in log and "Focus the previous window" in log
for binding in ("ctrl + cmd - return : winch focus last",
                "# ctrl - comma : winch desktop prev",
                "# ctrl - period : winch desktop next",
                "# ctrl - return : winch desktop last",
                "# ctrl + alt + cmd - comma : winch move desktop prev",
                "# ctrl + alt + cmd - period : winch move desktop next",
                "shift + cmd - tab : winch-switch -desktop=all -hold=cmd -reverse",
                "shift + alt - tab : winch-switch -hold=option -reverse"):
    assert any(line.split() == binding.split() for line in config.read_text().splitlines())
assert "⌃ ⌥ Z" in log and "Toggle Zen" in log
assert any(line.split() == ["ctrl", "+", "alt", "-", "z", ":", "winch", "zen"] for line in config.read_text().splitlines())
assert "Winch setup complete." in log and "close this window" not in log
assert set(bindings) == {
    "cmd - tab", "shift + cmd - tab", "alt - tab", "shift + alt - tab",
    "ctrl + cmd - return", "ctrl + alt + cmd - return",
    *(f"{mods} - {key}" for mods in ("ctrl + cmd", "ctrl + alt", "ctrl + alt + cmd", "fn + ctrl")
      for key in ("left", "right", "up", "down")),
    *(f"ctrl + alt - {key}" for key in ("u", "i", "j", "k", "f", "c", "return", "backspace", "z")),
}
assert agent.exists() and "bootstrap" in (home / "launchctl").read_text(), log
assert "shortcuts active" in log
config.write_text("cmd - a : echo custom")
before = [p.read_bytes() for p in (profile, config, agent)]
calls = home / "launchctl"
assert "kickstart" not in calls.read_text()
install()
install("--setup", {})
assert before == [p.read_bytes() for p in (profile, config, agent)]
restart = f"kickstart -k gui/{os.getuid()}/io.github.cubicalmarks.winch-hotkey"
assert calls.read_text().count(restart) == 2, calls.read_text()

manager = home / ".local/bin/winch-manage"
os.environ.update(EDITOR="test-editor --wait", VISUAL="false")
assert manager.is_symlink()
log = install(answers={"Choose": iter(["2", "q"])}, manager=manager)
assert "2  Edit shortcuts in text editor" in log
assert (home / "edited").read_text().splitlines() == ["--wait", str(config)]
assert "Usage: winch-manage" in subprocess.check_output([manager, "-help"], text=True)
assert subprocess.run([manager], capture_output=True).returncode != 0
# A linked installation without a setup stamp must not restart the listener.
stamp = home / ".local/state/winch/setup"
stamp.unlink()
for _ in range(2):
    log = install(answers={"Choose": "q"}, manager=manager)
    assert "Check for updates" in log and "close this window" not in log
assert not stamp.exists()
assert calls.read_text().count(restart) == 2, calls.read_text()
listener = home / ".local/bin/winch-hotkey"
bundle = home / "Applications/Winch.app"
plist = plistlib.loads(agent.read_bytes())
assert plist["AssociatedBundleIdentifiers"] == plist["Label"]
assert plist["ProcessType"] == "Interactive"
assert plist["KeepAlive"] is True
assert plist["ThrottleInterval"] == 10
assert plist["EnvironmentVariables"]["WINCH_READY_FILE"] == str(home / ".local/state/winch/listener.pid")
assert plist["ProgramArguments"] == [str(bundle / "Contents/MacOS/winch-hotkey")]
assert plist["EnvironmentVariables"]["PATH"].split(":")[0] == str(bundle / "Contents/MacOS")
plist["ProgramArguments"] += ["-config", str(config)]
plist["EnvironmentVariables"]["CUSTOM"] = "preserved"
marker = home / "custom listener.pid"
plist["EnvironmentVariables"]["WINCH_READY_FILE"] = str(marker)
agent.write_bytes(plistlib.dumps(plist))
# Neither a failed unload nor a failed replacement should lose the working job.
previous = agent.read_bytes()
installer = bundle / "Contents/Resources/install-agent.sh"
# A plist with non-string arguments must fail before any service change.
agent.write_bytes(plistlib.dumps({**plist, "ProgramArguments": [*plist["ProgramArguments"], 1],
                                 "Program": plist["ProgramArguments"][0]}))
before_check = calls.read_text()
result = subprocess.run(["/bin/sh", installer, home / ".local", bundle], capture_output=True)
assert result.returncode != 0 and calls.read_text() == before_check
agent.write_bytes(previous)
for failure in ("fail-bootout", "fail-bootstrap"):
    flag = home / failure
    flag.touch()
    result = subprocess.run(["/bin/sh", installer, home / ".local", bundle], capture_output=True)
    assert result.returncode != 0 and agent.read_bytes() == previous, result
    assert (home / "loaded").exists()
    if failure == "fail-bootstrap":
        assert (home / "registered.plist").read_bytes() == previous
    else:
        flag.unlink()
# Changes to the menu and shortcuts leave the running listener and its plist intact.
marker.write_text("2147483646 paused")
assert subprocess.check_output([listener, "-status"]).strip() == b"paused"
preferences = home / ".config/winch/winch.conf"
assert not preferences.exists() and subprocess.check_output([listener, "-menu"]).strip() == b"hide"
preferences.write_text("# Winch\nother = value\n")
log = install(answers={"Choose": iter(["4", "3", "q"])}, manager=manager)
# The simulated listener cannot acknowledge a reload. Never report success on timeout.
assert "Hide menu bar icon" in log and "Reload unconfirmed" in log, log
assert preferences.read_text() == "# Winch\nother = value\nmenubar = true\n"
subprocess.run([listener, "-menu", "hide"], check=True)
assert preferences.read_text().endswith("menubar = false\n")
assert subprocess.check_output([listener, "-track-focus"]).strip() == b"off"
preferences.write_text(preferences.read_text() + "track-focus = false # include clicks\n")
subprocess.run([listener, "-track-focus", "on"], check=True)
assert subprocess.check_output([listener, "-track-focus"]).strip() == b"on"
assert preferences.read_text().endswith("menubar = false\ntrack-focus = true # include clicks\n")
subprocess.run([listener, "-track-focus", "off"], check=True)
assert subprocess.check_output([listener, "-track-focus"]).strip() == b"off"
assert calls.read_text().count(restart) == 2 and agent.read_bytes() == previous
# Updates restart the job and preserve user edits byte for byte.
before_update = calls.read_text()
install()
assert agent.read_bytes() == previous
assert preferences.read_text().endswith("track-focus = false # include clicks\n")
changes = calls.read_text()[len(before_update):]
assert restart in changes and "bootout" not in changes and "bootstrap" not in changes

config.write_text("invalid")
assert subprocess.run([listener, "-reload"]).returncode != 0
assert calls.read_text().count(restart) == 3
(home / "loaded").unlink()
for option in ("-pause", "-resume"):
    assert subprocess.run([listener, option], capture_output=True).returncode != 0
install()
assert calls.read_text().count(restart) == 3

os.environ.update(SHELL="/bin/bash", HOME=str(stage / "bash"))
install("--no-setup")
bash_profile = stage / "bash/.bash_profile"
assert not bash_profile.exists()
other_path = 'export PATH="$HOME/work/.local/bin:$PATH"'
bash_profile.write_text(other_path)
install("--setup", {"Add ~/.local": "y", "Create these": "n"})
assert bash_profile.read_text() == other_path + '\nexport PATH="$PATH:$HOME/.local/bin"\n'
# Recognize equivalent PATH entries without evaluating the profile.
bash_profile.write_text('export PATH=~/bin:~/.local/bin:$PATH')
install("--setup", {"Create these": "n"})
assert bash_profile.read_text() == 'export PATH=~/bin:~/.local/bin:$PATH'
# Exercise the exact bundled command without any terminal links.
home = stage / "finder home"
os.environ.update(HOME=str(home), SHELL="/bin/zsh")
bundle = home / "Applications/Winch.app"
shutil.copytree(stage / "expected/Winch.app", bundle)
assert os.access(bundle / "Contents/Resources/Setup.command", os.X_OK)
# macOS 27 rejects a LaunchAgent that inherits Safari's quarantine attribute.
agent = home / "Library/LaunchAgents" / agent.name
template = bundle / "Contents/Resources" / agent.name
subprocess.run(["xattr", "-w", "com.apple.quarantine", "0183;6b329e02;Safari;", template], check=True)
privacy = "x-apple.systempreferences:com.apple.preference.security?Privacy"
(home / "await-access").touch()
log = install(answers={"Link winch": "n", "Create these": "", "Start winch": "", "After granting": ""}, finder=True)
calls = home / "launchctl"
assert calls.read_text().count(restart) == 1
assert (home / "opened").read_text().strip() == privacy + "_Accessibility"
for name in ("opened", "await-access"):
    (home / name).unlink()
assert "com.apple.quarantine" not in subprocess.check_output(["xattr", agent], text=True)
assert "Usage: winch" in log
assert "Review each item" in log and "Live Updates" in log, log
assert "shortcuts active" in log and not (home / ".local/bin").exists()
preferences = home / ".config/winch/winch.conf"
assert "Hide Menu Bar Icon" in log and "Track Window Focus" in log
assert preferences.read_text() == "menubar = true\ntrack-focus = true\n"
subprocess.run([bundle / "Contents/MacOS/winch-hotkey", "-menu", "hide"], check=True)
assert "Winch setup complete." in log and "─" * 56 in log
assert "Try a command" in log and str(bundle / "Contents/MacOS/winch") in log, log
assert not (home / ".zshrc").exists()
assert len((home / ".local/state/winch/setup").read_text().strip()) == 40
log = install(answers={"Choose": "q"}, finder=True)
assert "Manage startup" in log and "Show menu bar icon" in log
assert preferences.read_text() == "menubar = false\ntrack-focus = true\n"
# Editing follows the agent, including malformed files that need repair.
original = agent.read_bytes()
plist = plistlib.loads(original)
custom = home / "custom shortcuts.conf"
custom.write_text("invalid")
plist["WorkingDirectory"] = str(home)
for path in (str(custom), custom.name):
    plist["ProgramArguments"] = [str(bundle / "Contents/MacOS/winch-hotkey"), "-config", path]
    agent.write_bytes(plistlib.dumps(plist))
    install(answers={"Choose": iter(["2", "q"])}, finder=True)
    assert (home / "edited").read_text().splitlines() == ["--wait", str(custom)]
    (home / "edited").unlink()
plist = plistlib.loads(original)
xdg = home / "custom config"
other = xdg / "winch/hotkeys.conf"
other.parent.mkdir(parents=True)
other.write_text("cmd - a : echo alternate")
for directory, search in ((xdg, str(home / "missing")), (home / "absent", f"relative:{home}/missing:{xdg}")):
    plist["EnvironmentVariables"]["XDG_CONFIG_HOME"] = str(directory)
    plist["EnvironmentVariables"]["XDG_CONFIG_DIRS"] = search
    agent.write_bytes(plistlib.dumps(plist))
    install(answers={"Choose": iter(["2", "q"])}, finder=True)
    assert (home / "edited").read_text().splitlines() == ["--wait", str(other)]
    (home / "edited").unlink()
plist["ProgramArguments"].append("-config")
agent.write_bytes(plistlib.dumps(plist))
log = install(answers={"Choose": iter(["1", "q"])}, finder=True)
assert "Check the shortcut arguments" in log and not (home / "opened").exists()
agent.write_bytes(original)

# A failed start must leave the saved agent unloaded and available to retry.
(home / "loaded").unlink()
(home / "fail-bootstrap").touch()
answers = {"Choose": iter(["5", "q"]), "Start the installed": ""}
log = install(answers=answers, finder=True)
assert "installed but unloaded" in log and "Couldn’t register" in log, log
assert not (home / "loaded").exists() and agent.read_bytes() == original
log = install(answers={"Choose": iter(["5", "q"]), "Start the installed": ""}, finder=True)
assert "shortcuts active" in log and (home / "loaded").exists(), log
assert plistlib.loads(agent.read_bytes()) == plistlib.loads(original)
# Check an already running job from the management menu. A stale PID
# cannot establish readiness. A later matching marker must finish the wait.
marker = home / ".local/state/winch/listener.pid"
marker.write_text("4567")
(home / "delayed").touch()


def check_permissions():
    choices = iter(["6", "q"])
    return install(answers={"Choose": choices, "After granting": "", "Press Return to retry": "n"}, finder=True)


log = check_permissions()
assert "shortcuts active" in log and "After granting" not in log, log
(home / "delayed").unlink()
marker.unlink()
log = check_permissions()
assert "couldn’t confirm" in log, log
assert calls.read_text().count(restart) == 1
assert not (home / "opened").exists()
marker.write_text("2147483646 waiting-permission")
(home / "fail-restart").touch()
log = install(answers={"Choose": iter(["8", "q"]), "Link winch": "n", "After granting": ""}, finder=True)
assert "Couldn’t restart shortcuts" in log and "Winch setup complete" not in log, log
(home / "fail-restart").unlink()
(home / "opened").unlink()
for system, pane in (("26.5.2", "Accessibility"), ("27.2", "Device Control and Data Access"),
                     ("27.3", "System & App Protection Override")):
    os.environ["test_macos"] = system
    if system == "27.3":
        (home / "fail-open").touch()
    log = check_permissions()
    assert (home / "opened").read_text().strip() == (privacy if system == "27.3" else privacy + "_Accessibility")
    (home / "opened").unlink()
    assert f"→ {pane}" in log and f"select {bundle}" in log, log
    assert ("Override System Protections" in log) == (system == "27.3"), log
    assert "Press Return to retry" in log and "shortcuts active" not in log, log
del os.environ["test_macos"]
(home / "fail-open").unlink()
marker.write_text("2147483646 waiting-validator")
log = check_permissions()
assert "retry automatically" in log and "shortcuts active" not in log and "corrected config" not in log, log
marker.write_text("2147483646 waiting-config")
log = check_permissions()
assert "Save a corrected config" in log and "shortcuts active" not in log, log
marker.unlink()
(home / "stopped").touch()
log = check_permissions()
assert "shortcuts active" in log
starts = [line for line in (home / "launchctl").read_text().splitlines() if line.startswith("kickstart gui/")]
assert starts == [f"kickstart gui/{os.getuid()}/io.github.cubicalmarks.winch-hotkey"], starts
# Replacing the app after deleting the config used to abort before the menu.
config = home / ".config/winch/hotkeys.conf"
stamp = home / ".local/state/winch/setup"
config.unlink()
stamp.write_text("previous build")
before = calls.read_text().count(restart)
log = install(answers={"Create these": "n", "Choose": "q"}, finder=True)
assert "Manage startup" in log and not config.exists(), log
assert calls.read_text().count(restart) == before
log = install(answers={"Create these": "", "Choose": "q"}, finder=True)
assert "shortcuts active" in log and "Manage startup" in log, log
assert config.read_bytes() == (bundle / "Contents/Resources/hotkeys.conf").read_bytes()
assert calls.read_text().count(restart) == before + 1
assert stamp.read_text() != "previous build"
config.write_text("invalid")
stamp.write_text("previous build")
log = install(answers={"Choose": "q"}, finder=True)
assert "Manage startup" in log and config.read_text() == "invalid", log
assert calls.read_text().count(restart) == before + 1
assert stamp.read_text() == "previous build"
log = install(answers={"Choose": iter(["9", "q"]), "Remove": "n"}, finder=True)
assert "Winch menu closed." in log and not (home / "opened").exists()
log = install(answers={"Choose": "9", "Remove": "y"}, finder=True)
assert (home / "opened").read_text().splitlines() == ["-R", str(bundle)]
assert "Move the selected Winch.app" in log and "Winch cleanup complete." in log
assert bundle.is_dir()
assert not (home / "Library/LaunchAgents" / agent.name).exists()
assert (home / ".config/winch/hotkeys.conf").is_file()
# Finder may be unavailable. Still finish and show the exact app path.
stamp.write_text("previous build")
(home / "fail-open").touch()
log = install(answers={"Choose": "9", "Remove": "y"}, finder=True)
assert f"Move {bundle} to the Trash" in log and "Winch cleanup complete." in log
print("Interactive onboarding tests passed")

# Use the packaged app, a simulated older version, and a local release.
# The separate installer tests exercise real Developer ID rejection.
home = stage / "update home"
os.environ.update(HOME=str(home), release_version=version)
bundle = home / "Applications/Winch.app"
install("--no-setup")
manager = home / ".local/bin/winch-manage"
config = home / ".config/winch/hotkeys.conf"
config.parent.mkdir(parents=True, exist_ok=True)
config.write_text("cmd - a : echo custom")

# Pause at the gap between renames. A second installer must leave the backup
# alone, and interrupting the first must restore the exact previous bundle.
original = bundle.stat().st_ino
move = stage / "mv"
move.write_text("""#!/bin/sh
set -eu
/bin/mv "$@"
if [ "$1" = "$HOME/Applications/Winch.app" ]; then
    if /bin/sh install.sh >"$HOME/second.log" 2>&1; then exit 1; fi
    kill -TERM "$PPID"
fi
""")
move.chmod(0o755)
try:
    interrupted = subprocess.run(["/bin/sh", "install.sh"], capture_output=True, text=True, timeout=30)
finally:
    move.unlink()
assert "Cannot reserve" in (home / "second.log").read_text()
assert interrupted.returncode != 0 and "Restoring Winch" in interrupted.stderr, interrupted
assert bundle.stat().st_ino == original and config.read_text() == "cmd - a : echo custom"
assert not list(bundle.parent.glob(".*winch-*"))

# A failed update must not leave new links behind on older installations.
extras = [manager, home / ".local/share/man/man1/winch.1", home / ".local/share/zsh/site-functions/_winch"]
for link in extras:
    link.unlink()
agent = home / "Library/LaunchAgents/io.github.cubicalmarks.winch-hotkey.plist"
agent.parent.mkdir(parents=True)
agent.write_text("invalid")
failed = subprocess.run(["/bin/sh", "install.sh"], capture_output=True, text=True)
assert failed.returncode != 0 and "Restoring Winch" in failed.stderr, failed
assert not any(link.is_symlink() for link in extras)
agent.unlink()
install()
assert all(link.is_symlink() for link in extras)

# Exercise the developer install with the verified test bundle and fake launchd.
def install_local(success=True):
    staging = home / "staging"
    shutil.copytree(bundle, staging / "bin/Winch.app")
    result = subprocess.run(
        ["/bin/sh", "-ec", '. "$1/Contents/Resources/install-app.sh"; replace_app "$1" development test "$2"',
         "test", bundle, staging], capture_output=True, text=True, timeout=30)
    assert (result.returncode == 0) == success, result
    return result.stdout + result.stderr


original = bundle.stat().st_ino
manager.unlink()
manager.write_text("unrelated")
assert "Keeping" in install_local(False)
assert manager.read_text() == "unrelated" and bundle.stat().st_ino == original
manager.unlink()
calls = home / "launchctl"
before = calls.read_text().count(restart)
assert "winch-hotkey: unloaded" in install_local() and manager.is_symlink()
assert calls.read_text().count(restart) == before
agent.write_bytes(plistlib.dumps({
    "Label": agent.stem,
    "ProgramArguments": [str(bundle / "Contents/MacOS/winch-hotkey"), "-config", str(config)],
}))
(home / "loaded").touch()
marker = home / ".local/state/winch/listener.pid"
marker.parent.mkdir(parents=True, exist_ok=True)
marker.write_text("2147483646")
assert "winch-hotkey: active" in install_local()
assert calls.read_text().count(restart) == before + 1
assert config.read_text() == "cmd - a : echo custom"
original = bundle.stat().st_ino
config.write_text("invalid")
assert "Restoring Winch" in install_local(False) and bundle.stat().st_ino == original
config.write_text("cmd - a : echo custom")
marker.write_text("2147483646 waiting-permission")
assert "waiting-permission" in install_local(False) and bundle.stat().st_ino == original
(home / "loaded").unlink()
agent.unlink()

binary = bundle / "Contents/MacOS/winch"
binary.write_text('#!/bin/sh\necho "winch $old_version"\n')
os.environ["old_version"] = "0.0.0"
(stage / "curl").write_text("""#!/bin/sh
set -eu
base=https://github.com/CubicalMarks/winch/releases
for url do :; done
case "$url" in
    "$base/latest") echo "$base/tag/v$release_version" ;;
    "$base/download/v$release_version/SHA256SUMS") shasum -a 256 "$archive" ;;
    "$base/download/v$release_version/$archive") cp "$fixture" "$6" ;;
    *) exit 1 ;;
esac
""")
signature = stage / "codesign"
signature.write_text("""#!/bin/sh
case "$1" in
    -dv) echo TeamIdentifier=TESTTEAM01 >&2 ;;
    --verify)
        case "$*" in
            *TESTTEAM01*) test ! -f "$HOME/reject-signature"; exit $? ;;
        esac ;;
esac
exec /usr/bin/codesign "$@"
""")
signature.chmod(0o755)


def update(*choices):
    return install(answers={"Choose": iter(["7", *choices])}, manager=manager)


os.environ["release_version"] = "1.2.3-beta"
assert "Could not identify" in update("q")
os.environ["release_version"] = version
os.environ["old_version"] = version
assert "up to date" in update("q", "q")
native = ["/bin/sh", bundle / "Contents/Resources/update.sh"]
assert subprocess.check_output([*native, "check"], text=True) == f"{version}\t{version}\tWinch is up to date.\n"
os.environ["old_version"] = version + "-dev+123"
assert "Update Winch" not in update("q", "q")
os.environ.update(old_version="0.1.0-dev+01add53", release_version="0.2.0")
assert "Update Winch" in update("q", "q")
os.environ.update(old_version="0.2.9-dev", release_version="0.2.10")
assert "Update Winch" in update("q", "q")
os.environ["old_version"] = "0.2.11-dev+123"
assert "Update Winch" not in update("q", "q")
os.environ.update(old_version="0.10.0", release_version="0.9.0")
assert "newer" in update("q", "q")
os.environ.update(old_version="0.9.0", release_version="0.10.0")
assert "Update Winch" in update("n", "q", "q")
assert (home / "opened").read_text().strip().endswith("/tag/v0.10.0")
os.environ.update(old_version="0.0.0", release_version=version)
assert subprocess.check_output([*native, "check"], text=True) == f"0.0.0\t{version}\t\n"
for previous, latest in [("0.0.0", "9.9.9"), ("0.0.1", version)]:
    result = subprocess.run([*native, "install", previous, latest], capture_output=True, text=True)
    assert result.returncode != 0 and "Versions changed" in result.stderr
(home / "reject-signature").touch()
assert "Winch updated." not in update("1", "q")
assert "old_version" in binary.read_text()
(home / "reject-signature").unlink()

# Existing links and the previous bundle survive a failed in-app upgrade.
agent.write_text("invalid")
failed = subprocess.run([*native, "install", "0.0.0", version], capture_output=True, text=True)
assert failed.returncode != 0 and "Restoring Winch" in failed.stderr
assert all(link.is_symlink() for link in extras)
assert "old_version" in binary.read_text()
agent.unlink()
os.environ["old_version"] = "0.0.0-dev+123"
assert "Winch updated." in update("1")
assert subprocess.check_output([binary, "-version"], text=True).strip() == "winch " + version
assert manager.is_symlink() and config.read_text() == "cmd - a : echo custom"
install(answers={"Choose": "9", "Remove": "y"}, manager=manager)
assert not manager.is_symlink() and config.exists()
manager.write_text("unrelated")
for tool in ("winch", "winch-switch", "winch-hotkey"):
    (manager.parent / tool).symlink_to(binary.parent / tool)
(home / ".local/state/winch/setup").touch()
install(answers={"Choose": "9", "Remove": "y"}, finder=True)
assert manager.read_text() == "unrelated"
print("Manager and update tests passed")

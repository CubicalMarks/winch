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
    "open": 'printf "%s\\n" "$@" > "$HOME/opened"\ntest ! -f "$HOME/fail-open"',
    "launchctl": """echo "$@" >> "$HOME/launchctl"
marker="$HOME/.local/state/winch/listener.pid"
case "$1" in
    bootstrap)
        if [ -f "$HOME/fail-bootstrap" ]; then unlink "$HOME/fail-bootstrap"; exit 1; fi
        cp "$3" "$HOME/registered.plist"
        touch "$HOME/loaded"; echo 2147483646 > "$marker" ;;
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


def install(mode="", answers=None, finder=False):
    pid, fd = pty.fork()
    if pid == 0:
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
            if b"Press Return to finish without waiting." in pending and (home / "no-marker").exists():
                os.write(fd, b"\n")
                pending = b""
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
    return transcript.decode()


log = install(answers={"Link winch": "n", "Create these": "n"})
version = (Path(__file__).resolve().parents[1] / "VERSION").read_text().strip()
assert f"Winch {version}  ·" in log
assert "Try a command" not in log
assert not (home / ".local/bin").exists()
assert not profile.exists() and not config.exists()
assert not (home / "opened").exists()
install()
assert not (home / ".local/bin").exists()
log = install("--setup", {"Link winch": "", "Add ~/.local": "",
                          "Create these": "", "Start winch": "y"})
assert profile.read_text().strip() == 'export PATH="$HOME/.local/bin:$PATH"', log
assert config.read_bytes() == (Path(__file__).resolve().parents[1] / "docs/examples/hotkeys.conf").read_bytes()
bindings = [line.split(":")[0].strip() for line in config.read_text().splitlines()
            if line.strip() and not line.startswith("#")]
assert f"{len(bindings)} bindings" in log and "cmd - tab" in bindings, log
assert "overrides macOS tiling" in log
assert "⌃ ⌥ Z" in log and "Toggle Zen" in log
assert any(line.split() == ["ctrl", "+", "alt", "-", "z", ":", "winch", "zen"] for line in config.read_text().splitlines())
assert "Winch setup complete." in log and "close this window" not in log
assert set(bindings) == {
    "cmd - tab", "alt - tab",
    *(f"{mods} - {key}" for mods in ("ctrl + cmd", "ctrl + alt", "fn + ctrl")
      for key in ("left", "right", "up", "down")),
    *(f"ctrl + alt - {key}" for key in ("1", "2", "3", "c", "return", "backspace", "z")),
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
# Updates reload the job in place and preserve user edits byte for byte.
before_update = calls.read_text()
install()
assert agent.read_bytes() == previous
changes = calls.read_text()[len(before_update):]
assert restart in changes and "bootout" not in changes and "bootstrap" not in changes

config.write_text("invalid")
assert subprocess.run([listener, "-reload"]).returncode != 0
assert calls.read_text().count(restart) == 3
(home / "loaded").unlink()
install()
assert calls.read_text().count(restart) == 3

os.environ.update(SHELL="/bin/bash", HOME=str(stage / "bash"))
install("--no-setup")
bash_profile = stage / "bash/.bash_profile"
assert not bash_profile.exists()
bash_profile.write_text("# existing settings")
install("--setup", {"Add ~/.local": "", "Create these": "n"})
assert bash_profile.read_text() == '# existing settings\nexport PATH="$HOME/.local/bin:$PATH"\n'
# Exercise the exact bundled command without any terminal links.
home = stage / "finder home"
os.environ.update(HOME=str(home), SHELL="/bin/zsh")
bundle = home / "Applications/Winch.app"
shutil.copytree(stage / "expected/Winch.app", bundle)
assert os.access(bundle / "Contents/Resources/Setup.command", os.X_OK)
log = install(answers={"Link winch": "n", "Create these": "", "Start winch": ""}, finder=True)
assert "Usage: winch" in log
assert "shortcuts active" in log and not (home / ".local/bin").exists()
assert "Winch setup complete." in log and "─" * 56 in log
assert "Try a command" in log and str(bundle / "Contents/MacOS/winch") in log, log
assert not (home / ".zshrc").exists()
assert len((home / ".local/state/winch/setup").read_text().strip()) == 40
log = install(answers={"Choose": "q"}, finder=True)
assert "Manage startup" in log and f"Winch {version}  ·" in log
# Editing follows the agent, including malformed files that need repair.
agent = home / "Library/LaunchAgents" / agent.name
original = agent.read_bytes()
plist = plistlib.loads(original)
custom = home / "custom shortcuts.conf"
custom.write_text("invalid")
plist["WorkingDirectory"] = str(home)
for path in (str(custom), custom.name):
    plist["ProgramArguments"] = [str(bundle / "Contents/MacOS/winch-hotkey"), "-config", path]
    agent.write_bytes(plistlib.dumps(plist))
    install(answers={"Choose": iter(["1", "q"])}, finder=True)
    assert (home / "opened").read_text().splitlines() == ["-e", str(custom)]
    (home / "opened").unlink()
plist = plistlib.loads(original)
xdg = home / "custom config"
other = xdg / "winch/hotkeys.conf"
other.parent.mkdir(parents=True)
other.write_text("cmd - a : echo alternate")
for directory, search in ((xdg, str(home / "missing")), (home / "absent", f"relative:{home}/missing:{xdg}")):
    plist["EnvironmentVariables"]["XDG_CONFIG_HOME"] = str(directory)
    plist["EnvironmentVariables"]["XDG_CONFIG_DIRS"] = search
    agent.write_bytes(plistlib.dumps(plist))
    install(answers={"Choose": iter(["1", "q"])}, finder=True)
    assert (home / "opened").read_text().splitlines() == ["-e", str(other)]
    (home / "opened").unlink()
plist["ProgramArguments"].append("-config")
agent.write_bytes(plistlib.dumps(plist))
log = install(answers={"Choose": iter(["1", "q"])}, finder=True)
assert "Check the shortcut arguments" in log and not (home / "opened").exists()
agent.write_bytes(original)

# A failed start must leave the saved agent unloaded and available to retry.
(home / "loaded").unlink()
(home / "fail-bootstrap").touch()
answers = {"Choose": iter(["3", "q"]), "Start the installed": ""}
log = install(answers=answers, finder=True)
assert "installed but unloaded" in log and "Couldn’t register" in log, log
assert not (home / "loaded").exists() and agent.read_bytes() == original
log = install(answers={"Choose": iter(["3", "q"]), "Start the installed": ""}, finder=True)
assert "shortcuts active" in log and (home / "loaded").exists(), log
assert plistlib.loads(agent.read_bytes()) == plistlib.loads(original)
# Check an already running job from the management menu. A stale PID
# cannot establish readiness. A later matching marker must finish the wait.
marker = home / ".local/state/winch/listener.pid"
marker.write_text("4567")
(home / "delayed").touch()


def check_permissions():
    choices = iter(["4", "q"])
    return install(answers={"Choose": choices}, finder=True)


log = check_permissions()
assert "continues automatically" in log and "shortcuts active" in log, log
(home / "delayed").unlink()
marker.unlink()
(home / "no-marker").touch()
log = check_permissions()
assert "couldn’t confirm" in log and "Retry after" not in log, log
assert "kickstart" not in (home / "launchctl").read_text()
marker.write_text("2147483646 waiting-permission")
log = check_permissions()
assert "keep waiting for permission" in log and "shortcuts active" not in log, log
marker.write_text("2147483646 waiting-validator")
log = check_permissions()
assert "retry automatically" in log and "shortcuts active" not in log and "corrected config" not in log, log
marker.write_text("2147483646 waiting-config")
log = check_permissions()
assert "Save a corrected config" in log and "shortcuts active" not in log, log
marker.unlink()
(home / "no-marker").unlink()
(home / "stopped").touch()
log = check_permissions()
assert "shortcuts active" in log
starts = [line for line in (home / "launchctl").read_text().splitlines() if line.startswith("kickstart")]
assert starts == [f"kickstart gui/{os.getuid()}/io.github.cubicalmarks.winch-hotkey"], starts
# Replacing the app after deleting the config used to abort before the menu.
config = home / ".config/winch/hotkeys.conf"
stamp = home / ".local/state/winch/setup"
calls = home / "launchctl"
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
log = install(answers={"Choose": iter(["6", "q"]), "Remove": "n"}, finder=True)
assert "Winch menu closed." in log and not (home / "opened").exists()
log = install(answers={"Choose": "6", "Remove": "y"}, finder=True)
assert (home / "opened").read_text().splitlines() == ["-R", str(bundle)]
assert "Move the selected Winch.app" in log and "Winch cleanup complete." in log
assert bundle.is_dir()
assert not (home / "Library/LaunchAgents" / agent.name).exists()
assert (home / ".config/winch/hotkeys.conf").is_file()
# Finder may be unavailable. Still finish and show the exact app path.
stamp.write_text("previous build")
(home / "fail-open").touch()
log = install(answers={"Choose": "6", "Remove": "y"}, finder=True)
assert f"Move {bundle} to the Trash" in log and "Winch cleanup complete." in log
print("Interactive onboarding tests passed")

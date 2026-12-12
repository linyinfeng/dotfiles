"""Smart window closer for Umbriel and Niri with Zellij session awareness."""

import argparse
import json
import os
import re
import subprocess
import sys
from dataclasses import dataclass
from typing import Any

ZELLIJ_APP_ID = "dev.zellij.Zellij"
RANDOM_SESSION_RE = re.compile(r"^[a-z]+-[a-z]+$")
IDLE_SHELLS = frozenset({"fish", "bash", "zsh", "sh", "nu", "elvish"})
BUSY_ATTENTION_STATUSES = frozenset({"Working", "NeedsYou", "Failed"})


@dataclass(frozen=True)
class Compositor:
    name: str
    close_cmd: tuple[str, ...]


def run_capture(cmd: list[str], *, timeout: float) -> str | None:
    try:
        result = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    if result.returncode != 0:
        return None
    return result.stdout


def detect_compositor() -> tuple[Compositor | None, tuple[str, str] | None]:
    if os.environ.get("UMBRIEL_SOCKET"):
        compositor = Compositor("umbriel", ("umbriel", "msg", "window-close"))
        out = run_capture(["umbriel", "focused-window"], timeout=1)
        if not out:
            return compositor, None
        lines = out.splitlines()
        line = lines[0] if lines else ""
        if not line:
            return compositor, None
        parts = line.split("\t")
        app_id = parts[0].removeprefix("*")
        title = parts[1] if len(parts) > 1 else ""
        return compositor, (app_id, title)

    if os.environ.get("NIRI_SOCKET"):
        compositor = Compositor("niri", ("niri", "msg", "action", "close-window"))
        out = run_capture(["niri", "msg", "-j", "focused-window"], timeout=1)
        if not out:
            return compositor, None
        try:
            data = json.loads(out)
        except json.JSONDecodeError:
            return compositor, None
        if not isinstance(data, dict):
            return compositor, None
        raw_app = data.get("app_id")
        raw_title = data.get("title")
        app_id = raw_app if isinstance(raw_app, str) else ""
        title = raw_title if isinstance(raw_title, str) else ""
        return compositor, (app_id, title)

    return None, None


def close_window(compositor: Compositor) -> int:
    try:
        result = subprocess.run(compositor.close_cmd, check=False)
    except OSError:
        return 1
    return result.returncode


def do_close(compositor: Compositor, *, dry_run: bool) -> int:
    if dry_run:
        print(f"ACTION: window-close ({compositor.name})")
        return 0
    return close_window(compositor)


def do_detach(
    compositor: Compositor, session: str, reason: str, *, dry_run: bool
) -> int:
    if dry_run:
        print(f"ACTION: detach session={session} ({reason})")
        return 0
    rc = close_window(compositor)
    if rc != 0:
        return rc
    try:
        subprocess.Popen(
            [
                "notify-send",
                "-t",
                "2000",
                "--",
                f"Detached Zellij: {session}",
                reason,
            ],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    except OSError:
        pass
    return 0


def do_kill(compositor: Compositor, session: str, *, dry_run: bool) -> int:
    if dry_run:
        print(f"ACTION: kill session={session} (delete-session -f)")
        return 0
    rc = close_window(compositor)
    if rc != 0:
        return rc
    try:
        subprocess.run(
            ["zellij", "delete-session", "-f", session],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=2,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        pass
    return 0


def nested_get(obj: Any, *keys: str) -> Any:
    cur = obj
    for key in keys:
        if not isinstance(cur, dict):
            return None
        cur = cur.get(key)
    return cur


def prog_name(cmd: Any) -> str:
    if cmd is None:
        return ""
    if not isinstance(cmd, str):
        raise TypeError("expected string pane_command")
    return cmd.split(" ", 1)[0].rsplit("/", 1)[-1]


def extract_pane_reasons(panes_json: str) -> str:
    panes = json.loads(panes_json)
    if not isinstance(panes, list):
        raise TypeError("expected pane array")

    reasons: list[str] = []
    for pane in panes:
        if not isinstance(pane, dict):
            raise TypeError("expected pane object")
        if pane.get("is_plugin") or pane.get("exited"):
            continue

        prog = prog_name(pane.get("pane_command"))
        if nested_get(pane, "command_state", "phase") == "Running":
            cmd_text = nested_get(pane, "command_state", "running", "command", "text")
            if not isinstance(cmd_text, str) or not cmd_text:
                cmd_text = "command"
            reasons.append(f"running: {cmd_text[:40]}")
        elif prog and prog not in IDLE_SHELLS:
            reasons.append(f"foreground: {prog}")

        attention = pane.get("attention")
        if not isinstance(attention, dict):
            attention = {}
        status = attention.get("status")
        if not isinstance(status, str) or not status:
            status = "Idle"
        if status in BUSY_ATTENTION_STATUSES:
            reasons.append(f"attention: {status}")
        elif status == "Done" and not attention.get("seen", False):
            reasons.append("unseen Done")

        if attention.get("watched") is True:
            reasons.append("watched pane")

    return "; ".join(sorted(set(reasons))[:2])


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="smart-window-close",
        description=(
            "Close the focused window; for Zellij terminal windows, delete "
            "single-client random-named sessions whose panes are all idle, "
            "and detach otherwise."
        ),
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Print the planned action without closing or deleting anything.",
    )
    args = parser.parse_args(argv)
    dry_run: bool = args.dry_run

    compositor, focused = detect_compositor()
    if compositor is None:
        if dry_run:
            print("ACTION: noop (no supported compositor)")
        return 0
    if focused is None:
        if dry_run:
            print("ACTION: noop (no focused window)")
        return 0

    app_id, title = focused
    if app_id != ZELLIJ_APP_ID:
        return do_close(compositor, dry_run=dry_run)

    session = title.removeprefix("zellij: ").partition(" | ")[0]
    if not session:
        return do_close(compositor, dry_run=dry_run)

    sessions_out = run_capture(["zellij", "list-sessions", "-s"], timeout=1)
    sessions = set(sessions_out.splitlines()) if sessions_out is not None else set()
    if session not in sessions:
        return do_close(compositor, dry_run=dry_run)

    clients_out = run_capture(
        ["zellij", "-s", session, "action", "list-clients"], timeout=1
    )
    if clients_out is None:
        return do_detach(compositor, session, "failed to list clients", dry_run=dry_run)

    client_lines = [line for line in clients_out.splitlines() if line.strip()]
    client_count = max(len(client_lines) - 1, 0)
    if client_count > 1:
        return do_close(compositor, dry_run=dry_run)

    if not RANDOM_SESSION_RE.fullmatch(session):
        return do_detach(compositor, session, "custom session name", dry_run=dry_run)

    panes_json = run_capture(
        ["zellij", "-s", session, "action", "list-panes", "--all", "--json"],
        timeout=1,
    )
    if panes_json is None:
        return do_detach(compositor, session, "failed to list panes", dry_run=dry_run)

    try:
        reasons = extract_pane_reasons(panes_json)
    except (ValueError, TypeError):
        return do_detach(compositor, session, "failed to parse panes", dry_run=dry_run)

    if reasons:
        return do_detach(compositor, session, reasons, dry_run=dry_run)
    return do_kill(compositor, session, dry_run=dry_run)


if __name__ == "__main__":
    sys.exit(main())

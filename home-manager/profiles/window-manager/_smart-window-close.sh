#!/usr/bin/env bash
set -euo pipefail

dry_run=0
if [[ "${1:-}" == "--dry-run" ]]; then
	dry_run=1
fi

compositor=""
app_id=""
title=""

if [[ -n "${UMBRIEL_SOCKET:-}" ]]; then
	compositor="umbriel"
	close_window() {
		umbriel msg window-close
	}
	line="$(timeout 1 umbriel focused-window 2>/dev/null || true)"
	if [[ -z "$line" ]]; then
		if ((dry_run == 1)); then
			printf 'ACTION: noop (no focused window)\n'
		fi
		exit 0
	fi
	IFS=$'\t' read -r raw_app title _ <<<"$line"
	app_id="${raw_app#\*}"
elif [[ -n "${NIRI_SOCKET:-}" ]]; then
	compositor="niri"
	close_window() {
		niri msg action close-window
	}
	focused_json="$(timeout 1 niri msg -j focused-window 2>/dev/null || true)"
	parsed="$(jq -r 'if . == null then "" else "\(.app_id // "")\t\(.title // "")" end' <<<"$focused_json" 2>/dev/null || true)"
	if [[ -z "$parsed" ]]; then
		if ((dry_run == 1)); then
			printf 'ACTION: noop (no focused window)\n'
		fi
		exit 0
	fi
	IFS=$'\t' read -r app_id title <<<"$parsed"
else
	if ((dry_run == 1)); then
		printf 'ACTION: noop (no supported compositor)\n'
	fi
	exit 0
fi

do_close() {
	if ((dry_run == 1)); then
		printf 'ACTION: window-close (%s)\n' "$compositor"
		exit 0
	fi
	close_window
	exit 0
}

do_detach() {
	local reason="$1"
	if ((dry_run == 1)); then
		printf 'ACTION: detach session=%s (%s)\n' "$session" "$reason"
		exit 0
	fi
	close_window
	notify-send -t 2000 "Detached Zellij: $session" "$reason" >/dev/null 2>&1 &
	exit 0
}

do_kill() {
	if ((dry_run == 1)); then
		printf 'ACTION: kill session=%s (delete-session -f)\n' "$session"
		exit 0
	fi
	close_window
	timeout 2 zellij delete-session -f "$session" >/dev/null 2>&1 || true
	exit 0
}

if [[ "$app_id" != "dev.zellij.Zellij" ]]; then
	do_close
fi

session="${title%% | *}"
if [[ -z "$session" ]]; then
	do_close
fi

sessions="$(timeout 1 zellij list-sessions -s 2>/dev/null || true)"
if ! printf '%s\n' "$sessions" | grep -Fxq -- "$session"; then
	do_close
fi

if ! clients_out="$(timeout 1 zellij -s "$session" action list-clients 2>/dev/null)"; then
	do_detach "failed to list clients"
fi

mapfile -t client_lines < <(printf '%s\n' "$clients_out" | grep '[^[:space:]]' || true)
client_count=$((${#client_lines[@]} > 0 ? ${#client_lines[@]} - 1 : 0))
if ((client_count > 1)); then
	do_close
fi

if [[ ! "$session" =~ ^[a-z]+-[a-z]+$ ]]; then
	do_detach "custom session name"
fi

if ! panes_json="$(timeout 1 zellij -s "$session" action list-panes --all --json 2>/dev/null)"; then
	do_detach "failed to list panes"
fi

if ! reasons="$(
	jq -r '
    def idle_shells: ["fish", "bash", "zsh", "sh", "nu", "elvish"];
    def prog_name($cmd):
      ($cmd // "")
      | split(" ")[0]
      | split("/")[-1];

    if type != "array" then
      error("expected array")
    else
      [
        .[]
        | select((.is_plugin | not) and (.exited | not))
        | (
            (prog_name(.pane_command?)) as $prog
            | if (.command_state.phase? == "Running") then
                "running: " + ((.command_state.running.command.text? // "command") | .[0:40])
              elif ($prog != "" and (idle_shells | index($prog) | not)) then
                "foreground: " + $prog
              else empty end
          ),
          (
            (.attention.status? // "Idle") as $st
            | if ($st == "Working" or $st == "NeedsYou" or $st == "Failed") then
                "attention: " + $st
              elif ($st == "Done" and ((.attention.seen? // false) | not)) then
                "unseen Done"
              else empty end
          ),
          (
            if (.attention.watched? == true) then
              "watched pane"
            else empty end
          )
      ]
      | unique
      | .[0:2]
      | join("; ")
    end
  ' <<<"$panes_json" 2>/dev/null
)"; then
	do_detach "failed to parse panes"
fi

if [[ -n "$reasons" ]]; then
	do_detach "$reasons"
else
	do_kill
fi

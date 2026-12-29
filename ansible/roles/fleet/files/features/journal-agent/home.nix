# Systemd user service and 30m timer that syncs the journal and runs agy on the top due AI task.
# Runs per-user (with linger in ../../hosts/nixos.nix) so it can use user git keys and the local checkout.
{
  config,
  lib,
  pkgs,
  ...
}: let
  repoDir = "${config.home.homeDirectory}/Projects/hlconv";
  journalDir = "${repoDir}/ansible/roles/docs/files/journal";
  stateFile = "${config.xdg.stateHome}/journal-agent/repeat-state.json";
  journalTasksScript = ./journal_tasks.py;

  journalAgentRun = pkgs.writeShellApplication {
    name = "journal-agent-run";
    runtimeInputs = [
      pkgs.antigravity-cli
      pkgs.coreutils
      pkgs.git
      pkgs.openssh
      pkgs.python3
    ];
    text = ''
            set -euo pipefail

            repo_dir="''${JOURNAL_AGENT_REPO_DIR:-${repoDir}}"
            journal_dir="''${JOURNAL_AGENT_DIR:-${journalDir}}"
            state_file="''${JOURNAL_AGENT_STATE_FILE:-${stateFile}}"
            agy_bin="''${JOURNAL_AGENT_AGY_BIN:-agy}"
            journal_file="$journal_dir/journal.qmd"

            if [[ ! -d "$repo_dir" ]] || [[ ! -d "$journal_dir" ]]; then
              echo "Missing repo or journal directory: $journal_dir" >&2
              exit 1
            fi

            git -C "$journal_dir" rev-parse --is-inside-work-tree >/dev/null

            branch="$(git -C "$journal_dir" rev-parse --abbrev-ref HEAD)"
            if [[ "$branch" == "HEAD" ]]; then
              echo "Journal is in detached HEAD state; refusing to sync." >&2
              exit 1
            fi

            # Wait briefly for NetworkManager after waking from sleep.
            if command -v nm-online >/dev/null 2>&1; then
              nm-online -q -t 30 || true
            fi

            # Pull remote changes first, then commit and push any local edits.
            git -C "$journal_dir" pull --rebase --autostash origin "$branch"

            if [[ -n "$(git -C "$journal_dir" status --porcelain)" ]]; then
              git -C "$journal_dir" add -A
              git -C "$journal_dir" commit -m "Sync local journal changes"
            fi

            if [[ -n "$(git -C "$journal_dir" rev-list "origin/$branch..HEAD" 2>/dev/null || true)" ]]; then
              git -C "$journal_dir" push origin "$branch"
            fi

            if [[ ! -f "$journal_file" ]]; then
              echo "Missing journal file: $journal_file" >&2
              exit 1
            fi

            # Resume the top open or repeating AI task in ## In-Progress, or move the
            # top due AI task from ## TODO into ## In-Progress.
            task_info="$(python3 "${journalTasksScript}" pick "$journal_file" "$state_file")"

            if [[ -z "$task_info" ]]; then
              echo "No due AI tasks in ## In-Progress or ## TODO."
              exit 0
            fi

            mapfile -t task_meta <<< "$task_info"
            task_status="''${task_meta[0]}"
            task_kind="''${task_meta[1]}"
            task_marker="''${task_meta[2]}"
            task_period="''${task_meta[3]}"
            top_task="$(printf '%s\n' "''${task_meta[@]:4}")"

            if [[ "$task_status" == "MOVED" ]]; then
              git -C "$journal_dir" add journal.qmd
              git -C "$journal_dir" commit -m "Move AI task to In-Progress"
              git -C "$journal_dir" push origin "$branch"
            fi

            if [[ "$task_kind" == "R" ]]; then
              prompt="Read AGENTS.md and ansible/roles/docs/files/journal/AGENTS.md first and follow their rules.

      Work ONLY on the active repeating task ($task_marker) now under ## In-Progress in ansible/roles/docs/files/journal/journal.qmd:
      $top_task

      Work on this task until this run is done and checked with real command output.
      Only when you are as confident as you can be that this run is complete and verified:
      1. Keep the item's format as AI - <task> $task_marker (do NOT change it to AI X or drop its repeat period).
      2. Move that item (and any indented continuation lines) from ## In-Progress to the bottom of ## TODO in ansible/roles/docs/files/journal/journal.qmd (NOT under ## Completed), so it runs again later. Do not delete it, and leave dated entries and other TODO items alone.
      3. Commit the finished work with a clear message.

      If you are blocked, unsure, or cannot verify the result, leave the item as AI - <task> $task_marker under ## In-Progress and explain what blocked it.

      End your final response with a short plain-text summary of what you did for implementation between these exact lines:
      <<<IMPLEMENTATION_SUMMARY>>>
      - what you built or changed
      - checks run or skipped
      - any blockers
      <<<END_IMPLEMENTATION_SUMMARY>>>
      Keep it short and plain. Do not put progress updates, markdown headings, code fences, or file:// links inside those markers."
            else
              prompt="Read AGENTS.md and ansible/roles/docs/files/journal/AGENTS.md first and follow their rules.

      Work ONLY on the active open AI - task (now under ## In-Progress in ansible/roles/docs/files/journal/journal.qmd):
      $top_task

      Work on this task until it is done and checked with real command output.
      Only when you are as confident as you can be that the task is complete and verified:
      1. Add AI X at the end of that item's first line (AI - <task> AI X).
      2. Move that item (and any indented continuation lines) from ## In-Progress to under ## Completed in ansible/roles/docs/files/journal/journal.qmd. Do not delete it, and leave dated entries and other TODO items alone.
      3. Commit the finished work with a clear message.

      If you are blocked, unsure, or cannot verify the result, leave the item as AI - <task> under ## In-Progress and explain what blocked it.

      End your final response with a short plain-text summary of what you did for implementation between these exact lines:
      <<<IMPLEMENTATION_SUMMARY>>>
      - what you built or changed
      - checks run or skipped
      - any blockers
      <<<END_IMPLEMENTATION_SUMMARY>>>
      Keep it short and plain. Do not put progress updates, markdown headings, code fences, or file:// links inside those markers."
            fi

            log_file="$(mktemp)"
            trap 'rm -f "$log_file"' EXIT

            repo_head_before="$(git -C "$repo_dir" rev-parse HEAD 2>/dev/null || true)"
            journal_head_before="$(git -C "$journal_dir" rev-parse HEAD 2>/dev/null || true)"

            run_started="$(date '+%Y-%m-%d %H:%M:%S %Z')"
            run_started_epoch="''${JOURNAL_AGENT_NOW:-$(date '+%s')}"
            cd "$repo_dir"
            agy_status=0
            set +e
            "$agy_bin" --mode auto --dangerously-skip-permissions --print-timeout 0s --print="$prompt" 2>&1 | tee "$log_file"
            agy_status=''${PIPESTATUS[0]}
            set -e
            run_finished="$(date '+%Y-%m-%d %H:%M:%S %Z')"

            python3 "${journalTasksScript}" record "$journal_file" "$state_file" "$run_started_epoch" "$agy_status" "$task_kind" "$task_period" "$top_task"

            # Append an implementation summary block under ## Journal -> ### Execution Logs.
            python3 "${journalTasksScript}" log "$journal_file" "$log_file" "$run_started" "$run_finished" "$task_status" "$agy_status" "$top_task" \
              --repo-dir "$repo_dir" \
              --repo-head-before "$repo_head_before" \
              --journal-dir "$journal_dir" \
              --journal-head-before "$journal_head_before"

            if [[ -n "$(git -C "$journal_dir" status --porcelain)" ]]; then
              git -C "$journal_dir" add -A
              git -C "$journal_dir" commit -m "Update journal after AI task run"
            fi

            if [[ -n "$(git -C "$journal_dir" rev-list "origin/$branch..HEAD" 2>/dev/null || true)" ]]; then
              git -C "$journal_dir" pull --rebase origin "$branch"
              git -C "$journal_dir" push origin "$branch"
            fi

            exit "$agy_status"
    '';
  };

  journalRemind = pkgs.writeShellApplication {
    name = "journal-remind";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
      pkgs.libnotify
      pkgs.openssh
      pkgs.python3
    ];
    text = ''
      set -euo pipefail

      title="Reminder"
      send_desktop=1
      push_git=1

      usage() {
        echo "Usage: journal-remind [--title TITLE] [--no-desktop] [--no-push] <message...>" >&2
      }

      while [[ $# -gt 0 ]]; do
        case "$1" in
          --title)
            if [[ $# -lt 2 ]]; then
              usage
              exit 2
            fi
            title="$2"
            shift 2
            ;;
          --no-desktop)
            send_desktop=0
            shift
            ;;
          --no-push)
            push_git=0
            shift
            ;;
          -h | --help)
            usage
            exit 0
            ;;
          --)
            shift
            break
            ;;
          -*)
            echo "Unknown option: $1" >&2
            usage
            exit 2
            ;;
          *)
            break
            ;;
        esac
      done

      message="$*"
      if [[ -z "''${message// /}" ]]; then
        usage
        exit 2
      fi

      if ((send_desktop)); then
        if command -v notify-send >/dev/null 2>&1; then
          if ! notify-send "$title" "$message"; then
            echo "Warning: desktop notification failed; still saving mobile reminder." >&2
          fi
        else
          echo "Warning: notify-send not found; still saving mobile reminder." >&2
        fi
      fi

      journal_dir="''${JOURNAL_AGENT_DIR:-${journalDir}}"
      reminders_file="$journal_dir/reminders.md"

      if ((push_git)); then
        if [[ ! -d "$journal_dir" ]]; then
          echo "Missing journal directory: $journal_dir" >&2
          exit 1
        fi
        git -C "$journal_dir" rev-parse --is-inside-work-tree >/dev/null
        branch="$(git -C "$journal_dir" rev-parse --abbrev-ref HEAD)"
        if [[ "$branch" == "HEAD" ]]; then
          echo "Journal is in detached HEAD state; refusing to sync." >&2
          exit 1
        fi
        git -C "$journal_dir" pull --rebase --autostash origin "$branch"
      fi

      added_line="$(python3 "${journalTasksScript}" remind "$reminders_file" "$message")"
      echo "Saved mobile reminder: $added_line"

      if ((push_git)); then
        git -C "$journal_dir" add reminders.md
        if ! git -C "$journal_dir" diff --cached --quiet -- reminders.md; then
          git -C "$journal_dir" commit -m "Add mobile reminder" -- reminders.md
        fi
        if [[ -n "$(git -C "$journal_dir" rev-list "origin/$branch..HEAD" 2>/dev/null || true)" ]]; then
          git -C "$journal_dir" push origin "$branch"
        fi
      fi
    '';
  };
in {
  home.packages = [journalAgentRun journalRemind];

  systemd.user.services.journal-agent = {
    Unit = {
      Description = "Sync journal and run agy on the top due AI task";
      # Keep an active run alive during home-manager switches.
      X-RestartIfChanged = false;
    };

    Service = {
      # `oneshot` stops overlapping runs if an agy turn takes over 30m.
      Type = "oneshot";
      # Block sleep and idle for the whole run, then release the lock on exit.
      ExecStart = "${pkgs.systemd}/bin/systemd-inhibit --what=sleep:idle --who=journal-agent --why=\"Running journal-agent task\" --mode=block ${lib.getExe journalAgentRun}";
      WorkingDirectory = repoDir;
      Environment = [
        "PATH=/run/wrappers/bin:%h/.nix-profile/bin:/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin"
      ];
      Nice = 10;
      IOSchedulingClass = "best-effort";
    };
  };

  systemd.user.timers.journal-agent = {
    Unit.Description = "Run journal-agent every 30 minutes";

    Timer = {
      # Run on the hour and half-hour with tight accuracy and catch-up on wake.
      OnCalendar = "*:00/30";
      AccuracySec = "5s";
      Persistent = true;
      WakeSystem = true;
      Unit = "journal-agent.service";
    };

    Install.WantedBy = ["timers.target"];
  };
}

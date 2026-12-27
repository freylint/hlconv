# Systemd user service and 30m timer that syncs the journal and runs agy on the top [AI:O]/[AI:R] task.
# Runs per-user (with linger in ../../hosts/nixos.nix) so it can use user git keys and the local checkout.
{
  config,
  lib,
  pkgs,
  ...
}: let
  repoDir = "${config.home.homeDirectory}/Projects/hlconv";
  journalDir = "${repoDir}/ansible/roles/docs/files/journal";

  journalAgentRun = pkgs.writeShellApplication {
    name = "journal-agent-run";
    runtimeInputs = with pkgs; [
      antigravity-cli
      coreutils
      git
      openssh
      python3
    ];
    text = ''
            set -euo pipefail

            repo_dir="''${JOURNAL_AGENT_REPO_DIR:-${repoDir}}"
            journal_dir="''${JOURNAL_AGENT_DIR:-${journalDir}}"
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

            # Resume the top [AI:O] or [AI:R] task in ## In-Progress, or move the
            # top [AI:O] or [AI:R] task from ## TODO into ## In-Progress.
            task_info="$(
              python3 - "$journal_file" <<'PY'
      import pathlib
      import re
      import sys

      path = pathlib.Path(sys.argv[1])
      lines = path.read_text(encoding="utf-8").splitlines(keepends=True)

      def find_section_bounds(all_lines, heading_prefix):
          start = None
          for idx, line in enumerate(all_lines):
              if line.startswith(heading_prefix):
                  start = idx + 1
                  break
          if start is None:
              return None, None
          end = len(all_lines)
          for idx in range(start, len(all_lines)):
              if all_lines[idx].startswith("## "):
                  end = idx
                  break
          return start, end

      def find_top_open_task(all_lines, start, end):
          for idx in range(start, end):
              match = re.match(r"^- \[AI:([OR])\]", all_lines[idx])
              if match:
                  t_end = idx + 1
                  while t_end < end and re.match(r"^  +\S", all_lines[t_end]):
                      t_end += 1
                  return idx, t_end, match.group(1)
          return None, None, None

      inprog_start, inprog_end = find_section_bounds(lines, "## In-Progress")
      if inprog_start is not None:
          t_start, t_end, task_kind = find_top_open_task(lines, inprog_start, inprog_end)
          if t_start is not None:
              print("RESUMED")
              print(task_kind)
              for i in range(t_start, t_end):
                  print(f"{i + 1}:{lines[i].rstrip()}")
              sys.exit(0)

      todo_start, todo_end = find_section_bounds(lines, "## TODO")
      if todo_start is None or inprog_start is None:
          sys.exit(0)

      t_start, t_end, task_kind = find_top_open_task(lines, todo_start, todo_end)
      if t_start is None:
          sys.exit(0)

      task_lines = [line if line.endswith("\n") else line + "\n" for line in lines[t_start:t_end]]
      updated = lines[:t_start] + lines[t_end:]

      # Recompute In-Progress bounds after removing the task from TODO.
      inprog_start, inprog_end = find_section_bounds(updated, "## In-Progress")
      insert_at = inprog_start
      while insert_at < inprog_end and updated[insert_at].strip() == "":
          insert_at += 1

      prefix = []
      if insert_at == inprog_start:
          prefix = ["\n"]
      suffix = []
      if insert_at < len(updated) and updated[insert_at].strip() != "":
          suffix = ["\n"]

      updated = updated[:insert_at] + prefix + task_lines + suffix + updated[insert_at:]
      path.write_text("".join(updated), encoding="utf-8")

      print("MOVED")
      print(task_kind)
      for offset, line in enumerate(task_lines):
          print(f"{insert_at + len(prefix) + offset + 1}:{line.rstrip()}")
      PY
            )"

            if [[ -z "$task_info" ]]; then
              echo "No open [AI:O] or [AI:R] tasks in ## In-Progress or ## TODO."
              exit 0
            fi

            task_status="$(printf '%s\n' "$task_info" | head -n 1)"
            task_kind="$(printf '%s\n' "$task_info" | tail -n +2 | head -n 1)"
            top_task="$(printf '%s\n' "$task_info" | tail -n +3)"

            if [[ "$task_status" == "MOVED" ]]; then
              git -C "$journal_dir" add journal.qmd
              git -C "$journal_dir" commit -m "Move AI task to In-Progress"
              git -C "$journal_dir" push origin "$branch"
            fi

            if [[ "$task_kind" == "R" ]]; then
              prompt="Read AGENTS.md and ansible/roles/docs/files/journal/AGENTS.md first and follow their rules.

      Work ONLY on the active [AI:R] repeating task (now under ## In-Progress in ansible/roles/docs/files/journal/journal.qmd):
      $top_task

      Work on this task until this run is done and checked with real command output.
      Only when you are as confident as you can be that this run is complete and verified:
      1. Keep that item's marker as [AI:R] (do NOT change it to [AI:X]).
      2. Move that item (and any indented continuation lines) from ## In-Progress to the bottom of ## TODO in ansible/roles/docs/files/journal/journal.qmd (NOT under ## Completed), so it runs again later. Do not delete it, and leave dated entries and other TODO items alone.
      3. Commit the finished work with a clear message.

      If you are blocked, unsure, or cannot verify the result, leave the item as [AI:R] under ## In-Progress and explain what blocked it."
            else
              prompt="Read AGENTS.md and ansible/roles/docs/files/journal/AGENTS.md first and follow their rules.

      Work ONLY on the active [AI:O] task (now under ## In-Progress in ansible/roles/docs/files/journal/journal.qmd):
      $top_task

      Work on this task until it is done and checked with real command output.
      Only when you are as confident as you can be that the task is complete and verified:
      1. Change that item's [AI:O] to [AI:X].
      2. Move that item (and any indented continuation lines) from ## In-Progress to under ## Completed in ansible/roles/docs/files/journal/journal.qmd. Do not delete it, and leave dated entries and other TODO items alone.
      3. Commit the finished work with a clear message.

      If you are blocked, unsure, or cannot verify the result, leave the item as [AI:O] under ## In-Progress and explain what blocked it."
            fi

            log_file="$(mktemp)"
            trap 'rm -f "$log_file"' EXIT

            run_started="$(date '+%Y-%m-%d %H:%M:%S %Z')"
            cd "$repo_dir"
            agy_status=0
            set +e
            "$agy_bin" --mode auto --dangerously-skip-permissions --print-timeout 0s --print="$prompt" 2>&1 | tee "$log_file"
            agy_status=''${PIPESTATUS[0]}
            set -e
            run_finished="$(date '+%Y-%m-%d %H:%M:%S %Z')"

            # Append the run log as a fenced code block under ## Journal -> ### Execution Logs.
            python3 - "$journal_file" "$log_file" "$run_started" "$run_finished" "$task_status" "$agy_status" "$top_task" <<'PY'
      import pathlib
      import re
      import sys

      journal_path = pathlib.Path(sys.argv[1])
      raw_log = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8", errors="replace")
      run_started = sys.argv[3]
      run_finished = sys.argv[4]
      task_status = sys.argv[5]
      agy_status = sys.argv[6]
      raw_task = sys.argv[7]

      normalized = raw_log.replace("\r\n", "\n").replace("\r", "\n")
      cleaned_log = re.sub(r"\x1b\[[0-9;?]*[ -/]*[@-~]", "", normalized).strip("\n")
      if not cleaned_log.strip():
          cleaned_log = "(no output)"

      clean_task_lines = [re.sub(r"^\d+:", "", line) for line in raw_task.splitlines()]
      clean_task = "\n".join(clean_task_lines).strip()

      header = f"[{run_started} -> {run_finished}] status={task_status} exit={agy_status}\nTask: {clean_task}\n\n"
      block_content = header + cleaned_log

      runs = [len(m.group(0)) for m in re.finditer(r"`+", block_content)]
      fence = "`" * max(3, (max(runs) + 1) if runs else 3)
      fenced = [f"{fence}text\n"] + [line + "\n" for line in block_content.splitlines()] + [f"{fence}\n"]

      lines = journal_path.read_text(encoding="utf-8").splitlines(keepends=True)
      lines = [line if line.endswith("\n") else line + "\n" for line in lines]

      j_start = None
      for idx, line in enumerate(lines):
          if re.match(r"^## Journal(?:\s|$|\{)", line):
              j_start = idx + 1
              break

      if j_start is None:
          if lines and lines[-1].strip() != "":
              lines.append("\n")
          lines.append("## Journal\n")
          j_start = len(lines)
          j_end = len(lines)
      else:
          j_end = len(lines)
          for idx in range(j_start, len(lines)):
              if lines[idx].startswith("## "):
                  j_end = idx
                  break

      logs_start = None
      for idx in range(j_start, j_end):
          if re.match(r"^### Execution Logs(?:\s|$|\{)", lines[idx]):
              logs_start = idx + 1
              break

      if logs_start is not None:
          insert_at = j_end
          for idx in range(logs_start, j_end):
              if lines[idx].startswith("### ") or lines[idx].startswith("## "):
                  insert_at = idx
                  break
          while insert_at > logs_start and lines[insert_at - 1].strip() == "":
              del lines[insert_at - 1]
              insert_at -= 1
          prefix = ["\n"]
          suffix = ["\n"] if insert_at < len(lines) and lines[insert_at].strip() != "" else []
          lines = lines[:insert_at] + prefix + fenced + suffix + lines[insert_at:]
      else:
          insert_at = j_end
          while insert_at > j_start and lines[insert_at - 1].strip() == "":
              del lines[insert_at - 1]
              insert_at -= 1
          prefix = ["\n"]
          suffix = ["\n"] if insert_at < len(lines) and lines[insert_at].strip() != "" else []
          section = ["### Execution Logs\n", "\n"] + fenced
          lines = lines[:insert_at] + prefix + section + suffix + lines[insert_at:]

      journal_path.write_text("".join(lines), encoding="utf-8")
      PY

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
in {
  home.packages = [journalAgentRun];

  systemd.user.services.journal-agent = {
    Unit = {
      Description = "Sync journal and run agy on the top [AI:O] or [AI:R] task";
      After = ["network-online.target"];
      Wants = ["network-online.target"];
      # Keep an active run alive during home-manager switches.
      X-RestartIfChanged = false;
    };

    Service = {
      # `oneshot` stops overlapping runs if an agy turn takes over 30m.
      Type = "oneshot";
      ExecStart = "${pkgs.systemd}/bin/systemd-inhibit --what=sleep --who=journal-agent --why=\"Running journal-agent task\" --mode=block ${lib.getExe journalAgentRun}";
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
      OnBootSec = "5m";
      OnUnitActiveSec = "30m";
      Persistent = true;
      WakeSystem = true;
      Unit = "journal-agent.service";
    };

    Install.WantedBy = ["timers.target"];
  };
}

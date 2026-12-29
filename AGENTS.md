# Working in this repo

## Write at a sixth-grade reading level

Write so a sixth grader can read it. Use short sentences, common words, and
plain verbs. The rule is about the sentences, not the subject. The content
stays as technical as it has to be. The point is to make review fast.

This covers your own writing: answers, commit messages, and comments. It does
not cover text you are quoting. Every file in this repo already follows the
rule, so matching a file's voice means writing this way too.

- Say when something is unchecked, failed, or skipped. Never imply success.
- Back a claim about behaviour with one line of real output.
- Warn before a step that destroys something or cannot be undone.
- Do not put technical notes related to upstream issues in the comments of features.
- Any workspace build outputs should be directly in the build folder not in any subfolders.

## Act on your own

You are expected to work on your own from start to finish. Do not stop to ask
before making edits, running checks, building mods, or deploying.

You have authority to deploy this machine and build mods to check that your
changes work:

- Run `./install.sh d` to deploy this machine (`-e cicd_deploy_check=true` does
  a dry run).
- Run `./install.sh m` to run the Deadlock modding pipeline, or
  `./install.sh m --tags build` to build mods.

Use these when your task changes system config, home config, or mods, and back
your claim with real command output. Still warn before any step that destroys
data or cannot be undone.

## Run tasks through the orchestrator

Run every task in this repo through the orchestrator workflow in
`agents/orchestrator.md`. It leads seven specialist agents in `agents/`:
`plan`, `spawn`, `monitor`, `verify`, `pentest`, `integrate`, and
`retrospective`.

How to pick it up depends on your host tool:

- If `orchestrator` is already loaded as a subagent (such as in `agy` via
  `.agents/agents.json`), hand the task to the `orchestrator` subagent first
  and let it run the workflow.
- If `orchestrator` is not loaded as a named subagent (such as in `claude` CLI
  or another coding agent), read `agents/orchestrator.md` first and act as the
  orchestrator yourself. Spawn a subagent for each phase you need and tell it
  to follow its role file in `agents/<role>.md`. If your tool cannot spawn
  subagents, run the needed phases yourself in order.
- If you are already running as `orchestrator` or as one of the seven
  specialist subagents, do your assigned role directly. Do not spawn another
  `orchestrator`.

## Tasks an agent may take

They live in the journal, and so do their rules:
`ansible/roles/docs/files/journal/AGENTS.md`. That file is written to be read
on its own, because the agent picking a task up may have access to the journal
repository and nothing else. It is the only copy. Do not restate it here,
where it could drift.

What that file cannot know is that it is a SUBMODULE from where you are
standing. So from this repo's root, `--recurse-submodules` is not optional:

    git grep --recurse-submodules -n '^AI - '

A plain `git grep` finds NOTHING inside it. Measured, 0 hits against 2. The
`^AI - ` is there so the pattern matches real task lines at column 0 and not
the indented examples inside the rules themselves.

If the submodule is not checked out, you will find neither the rules nor the
tasks, which is the right answer: there is nothing there to do. `git submodule
update --init` fills it in.

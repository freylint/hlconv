# The monorepo's own Nix

This directory is a flake. It holds [`flake.nix`](flake.nix) and
[`breeze.nix`](breeze.nix), and it is the home for the Nix this repo authors
itself rather than fetches.

It has **no inputs and no `flake.lock`**. That is deliberate, and
[`flake.nix`](flake.nix) says what the first real package will cost: the one
tracked lock in this tree is the fleet's, and
[`../../fleet/tasks/graph/flake.yml`](../../fleet/tasks/graph/flake.yml) uses
it to find the fleet's flake root. A second lock makes that question
ambiguous.

## What it exports

| output | what it is | who reads it |
| --- | --- | --- |
| `lib.breeze` | the Breeze Dark palette, 14 colour strings | [`../tasks/check.yml`](../tasks/check.yml), and anything outside this repo |
| `packages.x86_64-linux` | the repo's own packages | nothing yet; it is empty |

Ask it yourself:

```
nix flake show "path:$PWD/ansible/roles/monorepo/files"
nix eval --json "path:$PWD/ansible/roles/monorepo/files#lib.breeze"
ansible-playbook ansible/monorepo.yml
```

## The palette

[`breeze.nix`](breeze.nix) is the palette. This flake exports it as
`lib.breeze`, and [`../tasks/check.yml`](../tasks/check.yml) checks it.

The fleet does not read it. A flake cannot name a file above its own root, and
Ansible writes nothing into the fleet's flake. So the fleet holds its own
colours in two modules:

- [`../../fleet/files/users/default.nix`](../../fleet/files/users/default.nix)
  — the terminal. Two colours, `view` and `text`.
- [`../../fleet/files/features/dev/home.nix`](../../fleet/files/features/dev/home.nix)
  — VS Code's colour theme. All fourteen.

If you change a colour here, change it in those two files too. Nothing checks
that they agree.

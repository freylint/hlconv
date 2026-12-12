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

## The palette's two homes

[`breeze.nix`](breeze.nix) is the original. A **byte-identical copy** is
written into the fleet's flake root, at
`ansible/roles/fleet/files/breeze.nix`, by
[`../../fleet/tasks/compose/render.yml`](../../fleet/tasks/compose/render.yml)
every time the fleet's gate runs.

The copy exists because a flake cannot name a file above its own root, and the
two modules that read the palette live inside the fleet's flake:

- [`../../fleet/files/users/default.nix`](../../fleet/files/users/default.nix)
  — the niri session: the bar, the launcher, the terminal, the lock screen.
  Ten of the fourteen colours.
- [`../../fleet/files/features/dev/home.nix`](../../fleet/files/features/dev/home.nix)
  — VS Code's whole colour theme and its token colours. All fourteen.

Both of them `import ../breeze.nix`, which is the copy, not this file. **Edit
this file.** An edit to the copy is thrown away on the next `fleet check`,
with the diff printed.

Two checks keep the two in step, and neither covers the other:

- [`../../fleet/tasks/graph/composer.yml`](../../fleet/tasks/graph/composer.yml)
  stands where the copy is written, and catches the gate's own write going
  wrong.
- [`../tasks/check.yml`](../tasks/check.yml) stands with the owner of the
  original, and catches a copy edited by somebody who has not run the gate
  since.

`breeze.nix` names no file by relative path, which is the one odd thing about
it. Its text exists at two paths, so a relative path that resolves from one
would not resolve from the other, and
[`../../fleet/tasks/graph/refs.yml`](../../fleet/tasks/graph/refs.yml) checks
every one of them from the directory the file sits in. The paths live here
instead, in the file that exists once.

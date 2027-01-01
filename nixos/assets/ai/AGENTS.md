# Host & shell conventions

- Prefer `rg` over `grep` and `fd` over `find`.
- Immutable NixOS: use `nix shell nixpkgs#<pkg> -c ...` for one-off missing CLIs; don't install binaries into `~/.local/bin`.
- Keep repos under `~/git`, use `cp --reflink=auto` for same-filesystem copies, and check disk space with `df -h / ~ ~/.t3/userdata`.
- Use `GIT_EDITOR=true` for non-interactive `git rebase --continue`, and `git switch --detach` when a branch is checked out in another worktree.
- Shared host: check `nproc`, `free -h`, and `/proc/pressure/{cpu,memory}` before heavy builds; use `systemd-run --user -d -E PATH --expand-environment=no` for processes that outlive the shell.
- GUI apps: call `screen_info` (`desktop` MCP) for a private display; prefix headless tests with `env -u DISPLAY` if a display is inherited.

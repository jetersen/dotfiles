# Host & shell conventions

- Prefer `rg` over `grep` for searching file contents.
- Prefer `fd` over `find` for locating files and directories.
- This machine runs immutable NixOS. For a one-off missing CLI, run `nix shell nixpkgs#<pkg> -c ...` instead of installing binaries into `~/.local/bin` or invoking `apt`.
- Keep repositories under `~/git`. Use `cp --reflink=auto` for copies on the same filesystem, and check disk space with `df -h / ~ ~/.t3/userdata`.
- Use `GIT_EDITOR=true` for non-interactive `git rebase --continue`, and `git switch --detach` if a branch is already checked out in another worktree.
- Multiple agents may share this host: check `nproc`, `free -h`, and `/proc/pressure/{cpu,memory}` before heavy builds, and lower parallelism if memory is tight.
- For work that must outlive the current shell, use `systemd-run --user -d -E PATH --expand-environment=no`.
- Agent shells start headless; call `screen_info` from the `desktop` MCP for visible GUI apps, and prefix headless tests with `env -u DISPLAY` if a display was inherited.

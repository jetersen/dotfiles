{
  runCommand,
  python3,
  gitMinimal,
}:
runCommand "worktree-audit"
  {
    nativeBuildInputs = [
      python3
      gitMinimal
    ];
  }
  ''
    cp -r ${../assets/skills/worktree-audit} "$out"
    chmod -R u+w "$out"
    patchShebangs "$out/scripts"
    python3 ${../tests/worktree-audit.py} "$out/scripts/audit"
  ''

{
  runCommand,
  sessionTools,
  workstationTools,
  writeShellScript,
  bash,
  gitMinimal,
  jq,
  sqlite,
}:
let
  audit = writeShellScript "worktree-audit" ''
    export PATH=${workstationTools}/bin:$PATH
    exec ${sessionTools}/bin/session-tools audit "$@"
  '';
in
runCommand "worktree-audit"
  {
    nativeBuildInputs = [
      gitMinimal
      jq
      sqlite
    ];
  }
  ''
    mkdir -p "$out/scripts"
    cp ${../assets/skills/worktree-audit/SKILL.md} "$out/SKILL.md"
    test -s "$out/SKILL.md"
    ln -s ${audit} "$out/scripts/audit"
    ${bash}/bin/bash ${../tests/worktree-audit.sh} "$out/scripts/audit"
  ''

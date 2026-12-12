{ sessionTools, writeShellScriptBin }:
writeShellScriptBin "unlock-keyring" ''
  exec ${sessionTools}/bin/session-tools unlock "$@"
''

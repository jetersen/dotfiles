{
  lib,
  runCommand,
  src,
}:
let
  overrides = [
    "blast-radius"
    "correct"
    "recall"
    "reflect"
  ];
  skillNames = overrides ++ [
    "benchmark-checklist"
    "why"
  ];
in
runCommand "pstack-skills" { passthru = { inherit skillNames; }; } ''
  for name in ${lib.escapeShellArgs skillNames}; do
    install -Dm644 "${src}/skills/$name/SKILL.md" "$out/$name/SKILL.md"
    cp ${src}/LICENSE "$out/$name/"
  done
  cd "$out"
  patch -p1 --fuzz=0 --forward --no-backup-if-mismatch < ${../patches/pstack/benchmark-checklist.patch}
  # Allow normal discovery outside Cursor and omit the uninstalled "how" skill.
  sed -i '/^disable-model-invocation: true$/d' */SKILL.md
  sed -i 's/ Use how for runtime behavior\.//g' why/SKILL.md
  ${lib.concatMapStringsSep "\n" (name: ''
    cp ${../assets/skills/${name}/SKILL.md} "${name}/SKILL.md"
  '') overrides}
''

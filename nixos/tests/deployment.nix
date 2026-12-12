{ pkgs, tools }:
let
  nix = pkgs.writeShellScriptBin "nix" ''
    set -euo pipefail
    if [[ $1 == eval ]]; then
      echo '{"checks":[".#checks.x86_64-linux.a",".#checks.x86_64-linux.b"],"shells":[".#devShells.x86_64-linux.rust"]}'
      exit
    fi
    [[ $1 == build ]]
    shift
    hash=/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
    if [[ $* == *--dry-run* ]]; then
      host=framework
      if [[ $1 == *rocket* ]]; then
        host=rocket
        sleep 0.1
        touch rocket-done
      fi
      if [[ $MODE == planner-failure && $host == framework ]]; then exit 1; fi
      for item in "$@"; do
        [[ $item != --* ]] || break
        case "$item" in
          *nixosConfigurations*) name=nixos-system-$host-fixture ;;
          *checks*) name=check ;;
          *devShells*) name=shell ;;
          *pc2mqtt*) name=deps ;;
          *proton*) name=proton ;;
          *) exit 1 ;;
        esac
        echo "$hash-$name"
      done | jq -Rs 'split("\n")[:-1] | map({drvPath: (. + ".drv"),outputs:
        ({out: .} + if endswith("-proton") and env.MODE != "missing-output"
          then {steamcompattool: (. + "-compat")} else {} end)})'
    else
      touch realized
      for item in "$@"; do
        [[ $item != --* ]] || break
        echo "$item"
      done | jq -Rs 'split("\n")[:-1] | map(split("^") | {drvPath: .[0], outputs:{
        (.[1]): ((.[0] | rtrimstr(".drv")) + (if .[1]=="steamcompattool" then "-compat" else "" end))
      }}) | reverse | if env.MODE == "wrong-output" then .[0].outputs.out="bad" else . end'
    fi
  '';
in
pkgs.runCommand "deployment-graph"
  {
    nativeBuildInputs = [
      tools
      nix
      pkgs.jq
    ];
  }
  ''
    export RUNNER_TEMP=$PWD CI_GCROOTS=$PWD/roots MODE=ok
    workstation-deploy graph
    for host in framework rocket; do
      expected=/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-$host-fixture
      test "$(cat "$host-system")" = "$expected"
      test "$(readlink "roots/ci-$host")" = "$expected"
    done
    test "$(wc -l < check-outputs)" -eq 1
    grep -q -- '-shell$' project-shells
    test -L roots/ci-proton-ge-1
    for MODE in missing-output planner-failure wrong-output; do
      rm -f realized rocket-done
      touch rocket-system
      if workstation-deploy graph; then exit 1; fi
      test -f rocket-done
      test ! -f rocket-system
      if [[ $MODE != wrong-output ]]; then test ! -f realized; else test -f realized; fi
    done
    touch "$out"
  ''

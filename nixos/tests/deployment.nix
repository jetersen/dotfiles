{ pkgs, tools }:
let
  nix = pkgs.writeShellScriptBin "nix" ''
    set -euo pipefail
    [[ $1 == build ]]
    shift
    hash=/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
    if [[ $* == *--dry-run* ]]; then
      # Each planner must start before any of the three can finish.
      case "$1" in
        *rocket*) touch started-rocket ;;
        *framework*) touch started-framework ;;
        .#ci-checks) touch started-checks ;;
        *) exit 1 ;;
      esac
      timeout 10 bash -c 'until [[ -f started-rocket && -f started-framework && -f started-checks ]]; do sleep 0.01; done'
      if [[ $1 == *rocket* ]]; then
        touch rocket-done
        echo "$hash-nixos-system-rocket-fixture"
      elif [[ $1 == .#ci-checks ]]; then
        [[ $MODE != planner-failure ]]
        echo "$hash-workstation-checks"
      else
        [[ $1 == *framework* && $2 == --no-update-lock-file ]]
        echo "$hash-nixos-system-framework-fixture"
      fi | jq -Rs 'split("\n")[:-1] | map({drvPath: (. + ".drv"),outputs:
        (if env.MODE == "missing-output" then {} else {out: .} end)})'
    else
      touch realized
      [[ $* != *--max-jobs* && $* != *--cores* ]]
      for item in "$@"; do
        [[ $item != --* ]] || break
        echo "$item"
      done | jq -Rs 'split("\n")[:-1] | map(split("^") | {drvPath: .[0], outputs:{
        (.[1]): (.[0] | rtrimstr(".drv"))
      }}) | reverse | if env.MODE == "wrong-output" then .[0].outputs.out="bad"
        elif env.MODE == "duplicate" then .[0]=.[1] else . end'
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
    test -L roots/ci-checks
    test ! -e ci-extras
    test ! -L roots/ci-extras
    for MODE in missing-output planner-failure wrong-output duplicate; do
      rm -f realized rocket-done started-*
      touch rocket-system cache-probes.json
      if workstation-deploy graph; then exit 1; fi
      test -f rocket-done
      test ! -f rocket-system
      test ! -f cache-probes.json
      if [[ $MODE == wrong-output || $MODE == duplicate ]]; then test -f realized; else test ! -f realized; fi
    done
    touch "$out"
  ''

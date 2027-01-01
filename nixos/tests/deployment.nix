{ pkgs, tools }:
let
  nix = pkgs.writeShellScriptBin "nix" ''
    set -euo pipefail
    if [[ $1 == path-info ]]; then
      [[ ''${MODE:-ok} != path-info-failure ]]
      shift
      while [[ $# -gt 0 && $1 == --* ]]; do
        if [[ $1 == --json-format ]]; then shift; fi
        shift
      done
      printf '%s\n' "$@" | jq -Rs '
        split("\n")[:-1]
        | map({
            key: .,
            value: {
              references: [],
              narSize: (if contains("-fixture") then 2097152 else 1048576 end)
            }
          })
        | from_entries
      '
      exit 0
    fi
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
      cat >&2 <<'EOF'
    warning: Git tree '/tmp/fixture' is dirty
    this derivation will be built:
      /nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-fixture-build.drv
    EOF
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
    export DOTFILES_HOSTS=framework,rocket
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

    # Exercise pre-rotation closure delta reporting, warning dedup, and step summary.
    rm -f started-* rocket-done realized
    ln -sfn ${pkgs.jq} roots/ci-framework
    ln -sfn ${tools} roots/ci-rocket
    export GITHUB_STEP_SUMMARY=$PWD/step-summary.md
    workstation-deploy graph > graph.stdout 2> graph.stderr
    grep -q "Closure delta for framework:" graph.stdout
    grep -q "Closure delta for rocket:" graph.stdout
    grep -q "Build plan: 1 local derivation(s), 0 path(s) to fetch" graph.stderr
    test "$(grep -c "warning: Git tree '/tmp/fixture' is dirty" graph.stderr)" -eq 1
    grep -q "| framework |" "$GITHUB_STEP_SUMMARY"
    grep -q "| rocket |" "$GITHUB_STEP_SUMMARY"

    # A path-info failure must remain non-fatal and still record the build plan summary.
    rm -f started-* rocket-done realized "$GITHUB_STEP_SUMMARY"
    ln -sfn ${pkgs.jq} roots/ci-framework
    ln -sfn ${tools} roots/ci-rocket
    MODE=path-info-failure workstation-deploy graph > graph-fail.stdout 2> graph-fail.stderr
    grep -q "Closure delta unavailable:" graph-fail.stderr
    grep -q "Local derivations built: \*\*1\*\*" "$GITHUB_STEP_SUMMARY"
    unset GITHUB_STEP_SUMMARY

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

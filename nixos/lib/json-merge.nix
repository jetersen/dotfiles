{ lib, pkgs }:
let
  # Atomic JSON merge helper: preserves existing keys and only replaces on diff.
  # Usage: merge_json [--private] [--slurp] <target> [jq args...] <filter>
  shellFunction = ''
    merge_json() {
      local private=0 slurp=0
      while (( $# > 0 )); do
        case "$1" in
          --private) private=1; shift ;;
          --slurp) slurp=1; shift ;;
          --) shift; break ;;
          *) break ;;
        esac
      done
      local target=$1 dir tmp current
      shift
      dir=$(dirname "$target")
      if (( private )); then
        install -d -m 700 "$dir"
      else
        mkdir -p "$dir"
      fi
      (
        if (( private )); then umask 077; fi
        tmp=$(mktemp "$dir/.$(basename "$target").XXXXXX")
        trap 'rm -f "$tmp"' EXIT
        if (( slurp )); then
          current=/dev/null
          if [[ -e "$target" ]]; then current="$target"; fi
          jq --slurp "$@" < "$current" > "$tmp"
        else
          current=/dev/stdin
          if [[ -s "$target" ]]; then current="$target"; fi
          jq "$@" "$current" <<< '{}' > "$tmp"
        fi
        if ! cmp -s "$tmp" "$target"; then
          mv "$tmp" "$target"
        fi
      )
    }
  '';
in
{
  inherit shellFunction;

  mkApp =
    {
      name,
      target,
      filter ? ". * $overlay[0]",
      overlay ? null,
      extraArgs ? [ ],
      private ? false,
      slurp ? false,
    }:
    let
      overlayFile =
        if overlay == null then
          null
        else if lib.isDerivation overlay || builtins.isPath overlay then
          overlay
        else
          pkgs.writeText "${name}-overlay.json" (builtins.toJSON overlay);
      filterFile = pkgs.writeText "${name}.jq" filter;
      flags = lib.optional private "--private" ++ lib.optional slurp "--slurp";
      jqArgs =
        lib.optionals (overlayFile != null) [
          "--slurpfile"
          "overlay"
          overlayFile
        ]
        ++ extraArgs
        ++ [
          "-f"
          filterFile
        ];
    in
    pkgs.writeShellApplication {
      inherit name;
      runtimeInputs = [
        pkgs.coreutils
        pkgs.diffutils
        pkgs.jq
      ];
      text = ''
        ${shellFunction}
        merge_json ${
          lib.optionalString (flags != [ ]) "${lib.escapeShellArgs flags} "
        }"${target}" ${lib.escapeShellArgs jqArgs}
      '';
    };
}

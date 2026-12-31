{
  pkgs,
  configurations,
  dotnetSdk,
  profile ? "system",
}:
let
  inherit (pkgs) lib;
  bannedCategories = [
    "-mbrola-voices-"
    "-python3\\.[0-9]+-ansible-(core-)?[0-9]"
  ];
  categoryRegex = lib.concatStringsSep "|" bannedCategories;
  allowedDotnet = lib.optionalAttrs (profile != "system") {
    info = pkgs.closureInfo { rootPaths = [ dotnetSdk ]; };
  };
  maxJdkCount = if profile == "system" then 0 else 1;
  profileRoot =
    cfg:
    if profile == "system" then
      cfg.system.path
    else if profile == "home" then
      cfg.home-manager.users.joseph.home.activationPackage
    else
      throw "Unsupported closure-guard profile: ${profile}";
  deployHosts = builtins.sort builtins.lessThan (
    builtins.filter (name: name != "installer") (builtins.attrNames configurations)
  );
  closures = map (
    host:
    let
      cfg = configurations.${host}.config;
    in
    {
      label = "${host}/${profile}";
      info = pkgs.closureInfo { rootPaths = [ (profileRoot cfg) ]; };
    }
  ) deployHosts;
in
pkgs.runCommand "closure-guard-${profile}"
  {
    nativeBuildInputs = [
      pkgs.coreutils
      pkgs.gnugrep
    ];
  }
  ''
    set -euo pipefail
    category_pattern=${lib.escapeShellArg categoryRegex}
    dotnet_pattern='-dotnet-sdk-(wrapped-)?[0-9]'
    jdk_pattern='-openjdk-(headless-)?[0-9]'
    max_jdks=${toString maxJdkCount}

    # Derive allowed .NET SDK store paths dynamically from packages.dotnet-sdk
    # so version bumps never leave stale hardcoded bans behind.
    ${
      if profile == "system" then
        '': > "$TMPDIR/allowed-dotnet"''
      else
        ''grep -E -e "$dotnet_pattern" ${allowedDotnet.info}/store-paths | sort -u > "$TMPDIR/allowed-dotnet"''
    }

    check_paths() {
      local label=$1 file=$2

      if matches=$(grep -E -e "$category_pattern" "$file"); then
        echo "Banned transitive dependency in $label:" >&2
        echo "$matches" >&2
        return 1
      fi

      grep -E -e "$dotnet_pattern" "$file" | sort -u > "$TMPDIR/found-dotnet" || true
      unexpected_dotnet=$(comm -23 "$TMPDIR/found-dotnet" "$TMPDIR/allowed-dotnet")
      if [[ -n "$unexpected_dotnet" ]]; then
        echo "Unexpected .NET SDK in $label (not in packages.dotnet-sdk):" >&2
        echo "$unexpected_dotnet" >&2
        return 1
      fi

      jdk_matches=$(grep -E -e "$jdk_pattern" "$file" | sort -u || true)
      if [[ -n "$jdk_matches" ]]; then
        jdk_count=$(printf '%s\n' "$jdk_matches" | wc -l)
      else
        jdk_count=0
      fi
      if (( jdk_count > max_jdks )); then
        echo "Too many OpenJDK runtimes in $label ($jdk_count > $max_jdks):" >&2
        echo "$jdk_matches" >&2
        return 1
      fi
    }

    # Verify every invariant catches synthetic regressions before trusting a pass.
    for sample in \
      /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-dotnet-sdk-8.0.428 \
      /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-dotnet-sdk-wrapped-8.0.428 \
      /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-mbrola-voices-0-unstable \
      /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-python3.14-ansible-14.6.0 \
      /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-python3.14-ansible-core-2.21.5; do
      printf '%s\n' "$sample" > "$TMPDIR/sample"
      if check_paths "self-test" "$TMPDIR/sample" 2>/dev/null; then
        echo "closure-guard self-test failed to reject: $sample" >&2
        exit 1
      fi
    done

    # Verify JDK cardinality catches both openjdk and openjdk-headless regressions.
    cat > "$TMPDIR/jdk-sample" <<'EOF'
    /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-openjdk-25.0.5.1+2
    /nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-openjdk-headless-21.0.13.1+2
    EOF
    if check_paths "self-test-jdk" "$TMPDIR/jdk-sample" 2>/dev/null; then
      echo "closure-guard self-test failed to reject excess OpenJDK runtimes" >&2
      exit 1
    fi

    ${lib.concatMapStringsSep "\n" (entry: ''
      check_paths ${lib.escapeShellArg entry.label} ${entry.info}/store-paths
    '') closures}

    touch "$out"
  ''

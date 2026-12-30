{
  pkgs,
  dotfilesPackages,
}:
let
  previewSdk = pkgs.dotnetCorePackages.sdk_11_0-bin;
in
{
  dotnet-preview = pkgs.mkShell {
    packages = [ previewSdk ];
    DOTNET_ROOT = "${previewSdk}/share/dotnet";
    # Override the combined SDK's inherited DOTNET_ROOT when entering this shell.
    shellHook = ''
      export DOTNET_ROOT=${previewSdk}/share/dotnet
    '';
  };
  python = pkgs.mkShellNoCC {
    packages = with pkgs; [
      (python3.withPackages (p: [ p.debugpy ]))
      uv
      ruff
      pyright
    ];
  };
  rust = pkgs.mkShell {
    packages = with pkgs; [
      rustc
      cargo
      rustfmt
      clippy
      cargo-audit
      cargo-bloat
      cargo-machete
      cargo-nextest
      trunk
      pkg-config
    ];
  };
  go = pkgs.mkShell {
    packages = with pkgs; [
      go
      golangci-lint
    ];
  };
  jvm = pkgs.mkShellNoCC {
    packages = [
      pkgs.jdk25
      (pkgs.maven.override { jdk_headless = pkgs.jdk25; })
      (pkgs.gradle.override { java = pkgs.jdk25; })
    ];
    JAVA_HOME = pkgs.jdk25.home;
  };
  ansible = pkgs.mkShellNoCC {
    packages = with pkgs; [
      ansible
      ansible-lint
    ];
  };
  pulumi = pkgs.mkShell {
    packages = with pkgs; [
      go_1_27
      git
      gh
      pulumictl
      dotfilesPackages.pulumi-cli
      dotfilesPackages.pulumi-schema-tools
      dotfilesPackages.pulumi-upgrade-provider
    ];
  };
}

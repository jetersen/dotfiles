{
  dotfilesPackages,
  lib,
  pkgs,
  pkgsUnstable,
  ...
}:
let
  # Other source-code types inherit text/plain; list structured data explicitly.
  textMimeTypes = [
    "text/plain"
    "text/markdown"
    "text/csv"
    "text/tab-separated-values"
    "text/x-log"
    "text/x-ini"
    "application/json"
    "application/yaml"
    "application/toml"
    "application/xml"
    "application/x-shellscript"
    "application/x-zerosize"
  ];
  darkOverride = {
    hidden = "#a6adc8";
    "tab.active_background" = "#45475a";
  };
  lightOverride = {
    hidden = "#5c5f77";
    "tab.active_background" = "#ccd0da";
  };
in
{
  home.packages = with pkgs; [
    slack
    tiny-rdm
    rustdesk-flutter
    pkgsUnstable.discord
    dotfilesPackages.dotnet-sdk
    (symlinkJoin {
      name = "${pkgsUnstable.proton-pass-cli.name}-desktop";
      paths = [ pkgsUnstable.proton-pass-cli ];
      nativeBuildInputs = [ makeWrapper ];
      # Persist the local encryption key in the login-unlocked Secret Service.
      postBuild = ''
        wrapProgram "$out/bin/pass-cli" --set-default PROTON_PASS_LINUX_KEYRING dbus
      '';
    })
    dotfilesPackages.pulumi-cli
    dotfilesPackages.pulumi-language-dotnet
    awscli2
    kubectl
    (google-cloud-sdk.withExtraComponents [ google-cloud-sdk.components.gke-gcloud-auth-plugin ])
  ];

  home.sessionVariables = {
    NIXOS_OZONE_WL = "1";
    DOTNET_ROOT = "${dotfilesPackages.dotnet-sdk}/share/dotnet";
  };

  programs.zed-editor = {
    enable = true;
    # Keep the editor compatible with the preserved workstation profile.
    package = pkgsUnstable.zed-editor.fhs;
    extraPackages = with pkgs; [
      nixd
      nixfmt
    ];
    extensions = [
      "csharp"
      "nix"
      "powershell"
    ];
    userSettings = {
      autosave = "on_focus_change";
      auto_update = false;
      cli_default_open_behavior = "existing_window";
      edit_predictions.provider = "copilot";
      agent = {
        commit_message_model = {
          provider = "copilot_chat";
          model = "gpt-5-mini";
        };
        commit_message_instructions = "Write a concise imperative commit subject. Add a body only when it clarifies non-obvious context.";
      };
      agent_servers = {
        github-copilot-cli.type = "registry";
        claude-acp.type = "registry";
        pi-acp = {
          type = "registry";
          default_config_options.thought_level = "low";
        };
      };
      ui_font_size = 16;
      buffer_font_size = 15;
      buffer_font_family = "JetBrainsMono Nerd Font";
      theme = {
        mode = "system";
        dark = "DankShell Dark";
        light = "DankShell Light";
      };
      theme_overrides = {
        "DankShell Dark" = darkOverride;
        "DankShell Light" = lightOverride;
        "DankShell Dark Transparent" = darkOverride;
        "DankShell Light Transparent" = lightOverride;
      };
      languages = {
        CSharp.language_servers = [ "roslyn" ];
        Nix = {
          language_servers = [ "nixd" ];
          formatter.external.command = "nixfmt";
        };
        PowerShell = {
          formatter = "language_server";
          format_on_save = "on";
        };
      };
      lsp.powershell-es.settings.powershell.codeFormatting.preset = "OTBS";
    };
  };

  xdg.mimeApps = {
    defaultApplications = lib.genAttrs textMimeTypes (_: [ "dev.zed.Zed.desktop" ]);
    associations.added =
      lib.genAttrs (
        textMimeTypes
        ++ [
          "text/html"
          "application/x-x509-ca-cert"
        ]
      ) (_: [ "dev.zed.Zed.desktop" ])
      // lib.genAttrs [ "text/plain" "text/markdown" ] (_: [
        "dev.zed.Zed.desktop"
        "dev.duxlabs.shell.notepad.desktop"
      ]);
  };
}

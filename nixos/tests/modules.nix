{
  pkgs,
  inputs,
  configurations,
}:
let
  inherit (pkgs) lib;
  inherit (builtins) elem head;
  pkgsUnstable = import inputs.nixpkgs-unstable {
    inherit (pkgs.stdenv.hostPlatform) system;
    config.allowUnfree = true;
  };
  deployHosts = builtins.sort builtins.lessThan (
    builtins.filter (name: name != "installer") (builtins.attrNames configurations)
  );
  framework = configurations.framework.config;
  mini = configurations.mini.config;
  rocket = configurations.rocket.config;
  rocketUnits = rocket.home-manager.users.joseph.systemd.user.services;
  socket = "/run/user/${toString rocket.users.users.joseph.uid}/pipewire-0";

  # Synthetic headless work-agent host verifying the decoupled workstation,
  # headless-agent, virtual-spaces, agent-disk, and work modules together.
  headlessAgent =
    (inputs.nixpkgs.lib.nixosSystem {
      system = pkgs.stdenv.hostPlatform.system;
      specialArgs = { inherit inputs pkgsUnstable; };
      modules = [
        inputs.self.nixosModules.workstation
        inputs.self.nixosModules.work
        inputs.self.nixosModules.agent-disk
        {
          networking.hostName = "agent-fixture";
          boot.loader.systemd-boot.enable = true;
          dotfiles = {
            pc2mqtt.enable = false;
            headlessAgent = {
              enable = true;
              hardwareWatchdog.enable = true;
            };
            virtualSpaces.enable = true;
            agentObservability.enable = true;
            agentDisk.device = "/dev/disk/by-id/nvme-test-agent";
          };
          sops.defaultSopsFile = ../secrets/rocket.yaml;
          system.stateVersion = "26.05";
        }
      ];
    }).config;
  headlessHome = headlessAgent.home-manager.users.joseph;
  headlessUnits = headlessHome.systemd.user.services;

  # Test relationships between modules that can each evaluate successfully alone.
  check = message: condition: lib.optional (!condition) message;
  workstation =
    host: c:
    let
      home = c.home-manager.users.joseph;
      services = c.systemd.services;
      upgrade = services.nixos-upgrade;
      retention = services.nixos-cache-retention;
      ts = c.services.tailscale;
      daemon = services.tailscaled;
      hasDesktop = c.dotfiles.desktop.enable;
      hasWork = c.dotfiles.work.enable;
      hasPc2mqtt = c.dotfiles.pc2mqtt.enable;
      hasBtrfs = c.services.btrfs.autoScrub.fileSystems != [ ];
      private = file: file.owner == "joseph" && file.mode == "0600";
      checkHost = label: check "${host}: ${label}";
      alacritty = builtins.fromTOML (builtins.readFile ../assets/config/alacritty/alacritty.toml);
    in
    checkHost "preserve the provisioned Tailscale identity, interface and DNS owner" (
      ts.enable
      && ts.package == framework.services.tailscale.package
      && elem "--experimental-multi-profile" ts.extraDaemonFlags
      && elem "--operator=joseph" ts.extraSetFlags
      && lib.hasInfix "test -s" daemon.serviceConfig.ExecStartPre
      && c.services.resolved.enable
      && c.services.resolved.settings.Resolve.LLMNR == "false"
      && c.networking.networkmanager.dns == "systemd-resolved"
      && c.environment.etc."resolv.conf".source == "/run/systemd/resolve/stub-resolv.conf"
      && elem {
        from = 60000;
        to = 61000;
      } c.networking.firewall.interfaces.${ts.interfaceName}.allowedUDPPortRanges
      && elem "zswap.enabled=0" c.boot.kernelParams
      && c.zramSwap.enable
      && !c.documentation.doc.enable
      && !c.documentation.info.enable
      && !c.documentation.nixos.enable
      && !c.documentation.man.cache.enable
      && !c.services.speechd.enable
      && !(home.xdg.configFile ? "dms/plugins/storageMonitor")
      && lib.any (pkg: lib.hasPrefix "python3-" (pkg.name or "")) c.environment.systemPackages
      && c.services.envfs.enable
      && home.systemd.user.timers ? git-worktree-prune
      && !elem pkgs.ansible c.environment.systemPackages
      && !elem pkgs.ansible home.home.packages
      && !elem pkgs.python3Packages.ansible-core c.environment.systemPackages
      && !elem pkgs.python3Packages.ansible-core home.home.packages
      && !elem pkgs.dotnet-outdated c.environment.systemPackages
      && !elem pkgs.dotnet-outdated home.home.packages
      && !elem pkgs.csharpier c.environment.systemPackages
      && !elem pkgs.csharpier home.home.packages
      && !home.programs.java.enable
      && (lib.any (pkg: (pkg.pname or "") == "tabularis") home.home.packages) == hasDesktop
      && (
        !hasBtrfs
        || (
          c.systemd.services."btrfs-scrub@".unitConfig.ConditionACPower == true
          && c.systemd.timers ? btrfs-balance
          && c.systemd.timers.btrfs-balance.timerConfig.OnCalendar != c.services.btrfs.autoScrub.interval
          && c.systemd.services.btrfs-balance.unitConfig.ConditionACPower == true
        )
      )
      && !c.virtualisation.docker.enable
      && c.virtualisation.docker.rootless.enable
      && c.virtualisation.docker.rootless.setSocketVariable
      && c.environment.etc ? "environment.d/60-docker-rootless.conf"
      && elem "DOCKER_HOST=unix://%t/docker.sock" home.systemd.user.services.t3code.Service.Environment
      && !elem "docker" c.users.users.joseph.extraGroups
      && c.systemd.user.services.docker.unitConfig.ConditionUser == "!@system"
      && (
        !hasDesktop
        || (
          c.systemd.user.services.wireplumber.unitConfig.ConditionUser == "!@system"
          && c.systemd.user.sockets.pipewire.unitConfig.ConditionUser == "!@system"
        )
      )
      && !elem pkgs.tiny-rdm home.home.packages
      && c.systemd.user.timers ? docker-build-cache
      && c.systemd.user.timers.docker-build-cache.timerConfig.OnCalendar == "weekly"
      && c.systemd.timers.nixos-cache-retention.timerConfig.OnCalendar == "weekly"
      && !(home.systemd.user.services ? codex)
      && !(home.systemd.user.services ? codex-idle-update)
      && !(home.systemd.user.timers ? codex-idle-update)
    )
    ++ checkHost "share private Git rules and gate work cloud secrets on dotfiles.work.enable" (
      lib.all (key: private c.sops.templates.${key}) [
        "git-work"
        "git-work-identity"
        "git-signers"
      ]
      && private c.sops.secrets.git-work-email
      && private c.sops.secrets.git-work-org
      && private c.sops.secrets.varlock-work-schema
      && lib.all (key: (c.sops.secrets ? ${key}) == hasWork) [
        "aws-config"
        "kube-config"
        "npm-config"
        "work-ecr-registry"
        "work-nuget-config"
        "victorialogs-mcp-url"
      ]
    )
    ++ checkHost "upgrade from the published system without rebooting" (
      c.system.autoUpgrade.enable
      && !c.system.autoUpgrade.allowReboot
      && !c.system.autoUpgrade.upgrade
      &&
        c.system.autoUpgrade.flake == "git+https://forgejo.jetersen.dev/jetersen/iac.git?ref=main#${host}"
      && lib.hasInfix "--flake ${lib.escapeShellArg (lib.removeSuffix "#${host}" c.system.autoUpgrade.flake)}" upgrade.script
      && lib.hasInfix "--host ${host}" upgrade.script
      && lib.hasInfix "max-jobs = 0" upgrade.environment.NIX_CONFIG
      && lib.hasInfix "narinfo-cache-negative-ttl = 0" upgrade.environment.NIX_CONFIG
      && c.nix.settings.narinfo-cache-negative-ttl > 0
      && elem "https://nix-cache.jetersen.dev/workstations?priority=41" c.nix.settings.substituters
      && c.nix.settings.download-buffer-size >= 64 * 1024 * 1024
      && c.nix.settings.min-free > 0
      && c.nix.settings.max-free > c.nix.settings.min-free
      && c.nix.optimise.automatic
      && c.nix.optimise.dates == [ "weekly" ]
      && !upgrade.restartIfChanged
      && !upgrade.unitConfig.X-StopOnRemoval
      && (
        if hasPc2mqtt then
          let
            mqtt = services.pc2mqtt;
          in
          lib.any (lib.hasSuffix "pc2mqtt --report-update-result") (
            lib.toList upgrade.serviceConfig.ExecStopPost
          )
          && mqtt.serviceConfig.LoadCredential == "config.json:${c.sops.secrets.pc2mqtt-config.path}"
          && lib.hasSuffix "queue-nixos-upgrade" mqtt.environment.PC2MQTT_UPDATE_COMMAND
          && c.systemd.paths.nixos-upgrade.pathConfig.PathExists == "/var/lib/pc2mqtt/upgrade-pending"
          && lib.any (lib.hasSuffix "/rm -f /var/lib/pc2mqtt/upgrade-pending") (
            lib.toList upgrade.serviceConfig.ExecStartPre
          )
          && mqtt.environment.PC2MQTT_CONFIG == "%d/config.json"
        else
          !(c.sops.secrets ? pc2mqtt-config) && !(c.systemd.paths ? nixos-upgrade)
      )
    )
    ++ checkHost "prune only system history and refresh retained binaries after GC and upgrades" (
      c.nix.gc.automatic
      && c.nix.gc.options == ""
      && lib.hasInfix "workstation-deploy prune" c.systemd.services.nix-gc.preStart
      && lib.all (unit: elem unit retention.after) [
        "nix-gc.service"
        "nix-optimise.service"
        "nixos-upgrade.service"
      ]
    )
    ++ checkHost "keep SSH config user-owned for FHS clients" (
      !home.home.file.".ssh/config".enable
      && elem "linkGeneration" home.home.activation.configureSsh.after
      && lib.hasInfix "/bin/install -m 600" home.home.activation.configureSsh.data
    )
    ++ lib.optionals hasDesktop (
      checkHost "match Dux folder handling, D-Bus activation, portal selection and Alacritty Fish shell" (
        home.xdg.mimeApps.defaultApplications."inode/directory" == [ "dev.duxlabs.files.desktop" ]
        && !(home.xdg.dataFile ? "dbus-1/services/org.freedesktop.FileManager1.service")
        && c.programs.dux-files.enable
        && c.xdg.portal.config.niri."org.freedesktop.impl.portal.FileChooser" == "dfiles"
        && alacritty.terminal.shell.program == "fish"
      )
    )
    ++
      checkHost "start T3 locally, expose it via Tailscale Serve and protect core services under pressure"
        (
          let
            units = home.systemd.user.services;
          in
          c.users.users.joseph.linger
          && c.users.users.joseph.shell == pkgs.bash
          && c.programs.fish.enable
          && lib.all (pkg: elem pkg c.environment.systemPackages) [
            pkgs.btop
            pkgs.bubblewrap
            pkgs.eza
            pkgs.fd
            pkgs.ffmpeg-headless
            pkgs.file
            pkgs.forgejo-cli
            pkgs.gh
            pkgs.gnumake
            pkgs.gnupg
            pkgs.hyperfine
            pkgs.kubectl
            pkgs.nixfmt
            pkgs.patchelf
            pkgs.pciutils
            pkgs.psmisc
            pkgs.ripgrep
            pkgs.shellcheck
            pkgs.sqlite
            pkgs.usbutils
            pkgs.xxd
            pkgs.xvfb-run
          ]
          && lib.any (pkg: (pkg.pname or "") == "varlock") c.environment.systemPackages
          && lib.any (pkg: (pkg.name or "") == "host-hygiene") c.environment.systemPackages
          && c.boot.kernel.sysctl."fs.inotify.max_user_watches" >= 1048576
          && c.boot.kernel.sysctl."vm.max_map_count" >= 1048576
          && c.boot.kernel.sysctl."kernel.panic" == 10
          && c.boot.kernel.sysctl."kernel.panic_on_oops" == 1
          && c.systemd.settings.Manager.DefaultLimitNOFILE == "65536:1048576"
          && c.systemd.user.settings.Manager.DefaultLimitNOFILE == "65536:1048576"
          && !c.systemd.services."user@1000".restartIfChanged
          && c.systemd.user.settings.Manager.DefaultOOMScoreAdjust > 0
          && units.t3code.Service.OOMScoreAdjust == -1000
          && units.t3code.Service.MemoryLow == c.systemd.user.slices.app.sliceConfig.MemoryLow
          && c.systemd.services."user@1000".serviceConfig.OOMScoreAdjust == -1000
          && lib.hasSuffix " serve --no-browser --host 127.0.0.1 --port 3773" (
            head units.t3code.Service.ExecStart
          )
          && units.t3code.Unit.X-SwitchMethod == "keep-old"
          && units.t3code-idle-update.Service.Type == "oneshot"
          && home.systemd.user.timers.t3code-idle-update.Install.WantedBy != [ ]
          && elem "t3code.service" units.t3code-serve.Install.WantedBy
          && lib.hasInfix "tailscale wait" units.t3code-serve.Service.ExecStartPre
          && lib.hasSuffix "tailscale serve --https=443 http://127.0.0.1:3773" (
            head units.t3code-serve.Service.ExecStart
          )
          && units.t3code-serve.Service.Restart == "always"
          && !elem 3773 c.networking.firewall.allowedTCPPorts
          && !elem 3773 (c.networking.firewall.interfaces.${ts.interfaceName}.allowedTCPPorts or [ ])
          && !lib.any (
            range: range.from <= 3773 && range.to >= 3773
          ) c.networking.firewall.allowedTCPPortRanges
          && !(home.xdg.desktopEntries ? t3code)
          && lib.all (name: services.${name}.serviceConfig.OOMScoreAdjust == -1000) [
            "sshd"
            "tailscaled"
            "NetworkManager"
          ]
        )
    ++ checkHost "share managed agent skills across Codex, Claude and Antigravity" (
      let
        skillFiles = lib.filterAttrs (name: _: lib.hasPrefix ".agents/skills/" name) home.home.file;
        skillNames = map (lib.removePrefix ".agents/skills/") (builtins.attrNames skillFiles);
        matchesAll =
          name:
          let
            agents = home.home.file.".agents/skills/${name}";
            claude = home.home.file.".claude/skills/${name}";
            antigravity = home.home.file.".gemini/config/skills/${name}";
          in
          agents.enable
          && claude.enable
          && antigravity.enable
          && antigravity.recursive
          && agents.source == claude.source
          && agents.source == antigravity.source;
      in
      elem "full-stop" skillNames
      && elem "neon-loop" skillNames
      && elem "worktree-audit" skillNames
      && lib.all matchesAll skillNames
      && !lib.any (lib.hasPrefix ".gemini/skills/") (builtins.attrNames home.home.file)
      &&
        lib.all
          (
            path:
            home.home.file.${path}.enable
            && home.home.file.${path}.force
            && home.home.file.${path}.source == ../assets/ai/AGENTS.md
          )
          [
            ".claude/CLAUDE.md"
            ".codex/AGENTS.md"
            ".gemini/GEMINI.md"
          ]
    );

  failures =
    lib.concatMap (host: workstation host configurations.${host}.config) deployHosts
    ++ workstation "agent-fixture" headlessAgent
    ++
      check
        "Headless agent fixture: decouple desktop and wire headless-agent, virtual-spaces and agent-disk"
        (
          !headlessAgent.dotfiles.desktop.enable
          && !(headlessAgent.programs ? dux-files && headlessAgent.programs.dux-files.enable)
          && headlessHome.home.sessionVariables.EDITOR == "nvim"
          && !(headlessHome.home.sessionVariables ? BROWSER)
          && !headlessAgent.systemd.targets.sleep.enable
          && !headlessAgent.systemd.targets.suspend.enable
          && headlessAgent.services.logind.settings.Login.HandlePowerKey == "ignore"
          && headlessAgent.powerManagement.cpuFreqGovernor == "performance"
          && !headlessAgent.boot.tmp.useTmpfs
          && headlessAgent.systemd.settings.Manager.RuntimeWatchdogSec == "30s"
          && headlessAgent.systemd.timers ? net-watchdog
          && headlessAgent.security.sudo.extraRules != [ ]
          && headlessHome.home.activation ? configureHeadlessT3
          && elem "render" headlessAgent.users.users.joseph.extraGroups
          && elem "video" headlessAgent.users.users.joseph.extraGroups
          && headlessAgent.systemd.user.slices."virtual-space-".sliceConfig.MemoryMax == "6G"
          && headlessUnits ? virtual-spaced
          && elem "DISPLAY" headlessUnits.virtual-spaced.Service.UnsetEnvironment
          && lib.any (pkg: (pkg.pname or "") == "virtual-spaces") headlessAgent.environment.systemPackages
          && elem pkgs.kopia headlessAgent.environment.systemPackages
          && headlessAgent.disko.devices.lvm_vg.agent-vg.lvs.root.content.format == "ext4"
          && headlessAgent.disko.devices.lvm_vg.agent-vg.lvs.t3.content.format == "xfs"
          && headlessAgent.disko.devices.lvm_vg.agent-vg.lvs.home.content.format == "xfs"
          && headlessAgent.fileSystems ? "/home/joseph/.t3/userdata"
          && headlessAgent.fileSystems ? "/home/joseph/.t3/runtime"
          && elem "BACKUP_S3_PREFIX=agents/agent-fixture/" headlessUnits.agent-backup.Service.Environment
          && elem "PATH=${pkgs.proton-pass-cli}/bin:/run/current-system/sw/bin" headlessUnits.agent-backup.Service.Environment
          && elem "BACKUP_HOST=agent-fixture" headlessUnits.agent-backup.Service.Environment
        )
    ++
      check "Mini: run as headless work agent host with virtual-spaces, GPU render nodes and agent-disk"
        (
          !mini.dotfiles.desktop.enable
          && mini.dotfiles.work.enable
          && !mini.dotfiles.pc2mqtt.enable
          && mini.dotfiles.headlessAgent.enable
          && mini.dotfiles.virtualSpaces.enable
          && mini.dotfiles.agentObservability.enable
          && mini.hardware.graphics.enable
          && elem "--accept-routes=false" mini.services.tailscale.extraSetFlags
          && mini.disko.devices.lvm_vg.agent-vg.lvs.root.content.format == "ext4"
          && mini.disko.devices.lvm_vg.agent-vg.lvs.t3.content.format == "xfs"
          && mini.disko.devices.lvm_vg.agent-vg.lvs.home.content.format == "xfs"
          && mini.boot.loader.systemd-boot.enable
          && mini.systemd.services ? homelab-runner
          && mini.systemd.services ? ci-podman
          && mini.systemd.services."container@dotfiles".serviceConfig.MemoryMax == "24G"
          && mini.environment.etc ? "claude-code/managed-settings.json"
          && mini.environment.etc ? "codex/managed_config.toml"
        )
    ++
      check "Rocket: enable desktop-safe AI host capabilities without breaking desktop power management"
        (
          rocket.dotfiles.work.enable
          && rocket.dotfiles.virtualSpaces.enable
          && rocket.environment.etc ? "claude-code/managed-settings.json"
          && rocket.environment.etc ? "codex/managed_config.toml"
          && !(framework.environment.etc ? "claude-code/managed-settings.json")
          && !(framework.environment.etc ? "codex/managed_config.toml")
          && rocketUnits ? virtual-spaced
          && elem "DISPLAY" rocketUnits.virtual-spaced.Service.UnsetEnvironment
          && rocket.systemd.timers ? net-watchdog
          && rocket.security.sudo.extraRules != [ ]
          && rocket.services.power-profiles-daemon.enable
          && !(rocket.systemd.targets ? sleep)
          && !(rocket.home-manager.users.joseph.home.activation ? configureHeadlessT3)
        )
    ++ check "Rocket: preserve LAN Tailscale profile and data SSD state" (
      elem "--accept-routes=false" rocket.services.tailscale.extraSetFlags
      && rocket.services.tailscale.interfaceName == "tailscale0"
      && rocket.systemd.services.tailscaled.serviceConfig.StateDirectory == "tailscale-multi-profile"
      && !(rocket.systemd.services.tailscaled.environment ? TS_EXPERIMENTAL_DNS_FALLBACK_PROBE)
      && !(lib.any (lib.hasPrefix "PATH=") rocketUnits.agent-backup.Service.Environment)
      && rocketUnits.agent-backup.Service.WorkingDirectory == "/home/joseph/git/iac"
      && rocketUnits.agent-backup.Unit.ConditionPathIsMountPoint == "/media/games"
      && elem "BACKUP_ROOT=/media/games/agent-observability/backup" rocketUnits.agent-backup.Service.Environment
      && elem "BACKUP_S3_PREFIX=agents/rocket/" rocketUnits.agent-backup.Service.Environment
      && elem "BACKUP_HOST=rocket" rocketUnits.agent-backup.Service.Environment
      && rocket.home-manager.users.joseph.systemd.user.timers.agent-backup.Timer.OnCalendar == "daily"
      && rocket.home-manager.users.joseph.home.sessionVariables.GOCACHE == "/media/games/cache/go-build"
      && rocket.home-manager.users.joseph.xdg.configFile ? "environment.d/60-go-cache.conf"
      && rocket.dotfiles.dms.sysmonGpuPciId == "0000:03:00.0"
      && elem "GOCACHE=/media/games/cache/go-build" rocketUnits.t3code.Service.Environment
      && !(rocket.environment.variables ? GOCACHE)
      && !(rocket.environment.etc ? "environment.d/60-go-cache.conf")
      && !(rocket.fileSystems ? "/home/joseph/.cache/go-build")
      && !(rocket.systemd.services ? go-build-cache-directory)
    )
    ++ check "Rocket: limit MQTT audio access to the watched PipeWire socket" (
      rocket.systemd.services.pc2mqtt.serviceConfig.ProtectHome == "tmpfs"
      && rocket.systemd.services.pc2mqtt.serviceConfig.BindReadOnlyPaths == [ "-${socket}" ]
      && rocket.systemd.paths.pc2mqtt-audio-session.pathConfig.PathChanged == socket
    )
    ++ check "Framework: restrict SSH to Tailscale and size zram above hibernation swap" (
      elem "--accept-routes=true" framework.services.tailscale.extraSetFlags
      && framework.services.tailscale.interfaceName == "tailscale-mp"
      &&
        framework.systemd.services.tailscaled.serviceConfig.StateDirectory == "tailscale-multi-profile-test"
      && framework.systemd.services.tailscaled.environment ? TS_EXPERIMENTAL_DNS_FALLBACK_PROBE
      && !framework.services.openssh.openFirewall
      &&
        elem 22
          framework.networking.firewall.interfaces.${framework.services.tailscale.interfaceName}.allowedTCPPorts
      && framework.zramSwap.memoryPercent == 25
      && elem "w /sys/class/power_supply/BAT1/charge_control_end_threshold - - - - 80" framework.systemd.tmpfiles.rules
      && lib.hasInfix ''KERNEL=="BAT1", TEST=="charge_control_end_threshold", ATTR{charge_control_end_threshold}="80"'' framework.services.udev.extraRules
      && framework.nix.distributedBuilds
      && framework.nix.settings.builders-use-substitutes
      && lib.any (
        m: m.hostName == "rocket.rockhopper-bleak.ts.net" && m.protocol == "ssh-ng"
      ) framework.nix.buildMachines
      && framework.programs.ssh.knownHosts ? "rocket.rockhopper-bleak.ts.net"
      && framework.dotfiles.dms.sysmonGpuPciId == "0000:00:02.0"
      && framework.dotfiles.dms.showBatteryWidget
      && framework.dotfiles.dms.extraSettings.batteryChargeLimit == 80
      && framework.dotfiles.dms.extraSettings.batteryScaleToChargeLimit == true
      && !rocket.dotfiles.dms.showBatteryWidget
      && elem "joseph" rocket.nix.settings.trusted-users
    )
    ++ check "Rocket: keep CachyOS caches behind Attic in substituter priority" (
      elem "https://cache.lantian.pub/lantian?priority=45" rocket.nix.settings.substituters
      && elem "https://cache.xinux.uz?priority=50" rocket.nix.settings.substituters
      && rocket.systemd.services."container@dotfiles".serviceConfig.MemoryMax == "12G"
      && !(rocket.services.snapper.configs ? root)
      && !rocket.services.input-remapper.enable
      && rocketUnits.music-assistant-on-demand.Unit.X-SwitchMethod == "keep-old"
    )
    ++ check "Rocket: keep exporters off the public firewall and tolerate late network startup" (
      !rocket.services.prometheus.exporters.node.openFirewall
      && !rocket.services.prometheus.exporters.process.openFirewall
      && lib.all (name: rocket.systemd.services.${name}.serviceConfig.Restart == "always") [
        "prometheus-node-exporter"
        "prometheus-process-exporter"
      ]
    );
in
assert lib.assertMsg (failures == [ ]) (lib.concatStringsSep "\n" failures);
pkgs.runCommand "module-contract-checks" { } ''
  set -euo pipefail
  mcp_cmd=$(printf '%s\n' ${lib.escapeShellArg headlessHome.home.activation.configureAiMcp.data} | awk '{print $2}')
  grep -q 'desktop-mcp' "$mcp_cmd"
  grep -q 'victorialogs' "$mcp_cmd"
  touch "$out"
''

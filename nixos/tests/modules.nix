{ pkgs, configurations }:
let
  inherit (pkgs) lib;
  inherit (builtins) elem head;
  framework = configurations.framework.config;
  rocket = configurations.rocket.config;
  rocketUnits = rocket.home-manager.users.joseph.systemd.user.services;
  socket = "/run/user/${toString rocket.users.users.joseph.uid}/pipewire-0";

  # Test relationships between modules that can each evaluate successfully alone.
  check = message: condition: lib.optional (!condition) message;
  workstation =
    host:
    let
      c = configurations.${host}.config;
      home = c.home-manager.users.joseph;
      services = c.systemd.services;
      upgrade = services.nixos-upgrade;
      retention = services.nixos-cache-retention;
      ts = c.services.tailscale;
      daemon = services.tailscaled;
      mqtt = services.pc2mqtt;
      isLaptop = host == "framework";
      private = file: file.owner == "joseph" && file.mode == "0600";
      checkHost = label: check "${host}: ${label}";
    in
    checkHost "preserve the provisioned Tailscale identity, interface and DNS owner" (
      ts.enable
      && ts.package == framework.services.tailscale.package
      && elem "--experimental-multi-profile" ts.extraDaemonFlags
      && elem "--operator=joseph" ts.extraSetFlags
      && elem "--accept-routes=${lib.boolToString isLaptop}" ts.extraSetFlags
      && ts.interfaceName == (if isLaptop then "tailscale-mp" else "tailscale0")
      &&
        daemon.serviceConfig.StateDirectory
        == (if isLaptop then "tailscale-multi-profile-test" else "tailscale-multi-profile")
      && lib.hasInfix "test -s" daemon.serviceConfig.ExecStartPre
      && (daemon.environment ? TS_EXPERIMENTAL_DNS_FALLBACK_PROBE) == isLaptop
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
      && !c.documentation.nixos.enable
      && !c.documentation.man.cache.enable
      && !c.services.speechd.enable
      && !(home.xdg.configFile ? "dms/plugins/storageMonitor")
      && elem pkgs.python3 home.home.packages
      && !elem pkgs.ansible home.home.packages
      && !elem pkgs.python3Packages.ansible-core home.home.packages
      && !elem pkgs.dotnet-outdated home.home.packages
      && !elem pkgs.csharpier home.home.packages
      && !home.programs.java.enable
      && lib.any (pkg: (pkg.pname or "") == "tabularis") home.home.packages
      && c.systemd.services."btrfs-scrub@".unitConfig.ConditionACPower == true
      && c.systemd.timers ? btrfs-balance
      && c.systemd.timers.btrfs-balance.timerConfig.OnCalendar != c.services.btrfs.autoScrub.interval
      && c.systemd.services.btrfs-balance.unitConfig.ConditionACPower == true
      && !c.virtualisation.docker.enable
      && c.virtualisation.docker.rootless.enable
      && c.virtualisation.docker.rootless.setSocketVariable
      && c.environment.etc ? "environment.d/60-docker-rootless.conf"
      && elem "DOCKER_HOST=unix://%t/docker.sock" home.systemd.user.services.t3code.Service.Environment
      && !elem "docker" c.users.users.joseph.extraGroups
      && c.systemd.user.services.docker.unitConfig.ConditionUser == "!@system"
      && c.systemd.user.services.wireplumber.unitConfig.ConditionUser == "!@system"
      && c.systemd.user.sockets.pipewire.unitConfig.ConditionUser == "!@system"
      && !elem pkgs.tiny-rdm home.home.packages
      && c.systemd.user.timers ? docker-build-cache
      && c.systemd.user.timers.docker-build-cache.timerConfig.OnCalendar == "weekly"
      && c.systemd.timers.nixos-cache-retention.timerConfig.OnCalendar == "weekly"
      && !(home.systemd.user.services ? codex)
      && !(home.systemd.user.services ? codex-idle-update)
      && !(home.systemd.user.timers ? codex-idle-update)
    )
    ++ checkHost "share private Git rules while reserving cloud access for Framework" (
      lib.all (key: private c.sops.templates.${key}) [
        "git-work"
        "git-work-identity"
        "git-signers"
      ]
      && private c.sops.secrets.git-work-email
      && private c.sops.secrets.git-work-org
      && private c.sops.secrets.varlock-work-schema
      && lib.all (key: (c.sops.secrets ? ${key}) == isLaptop) [
        "aws-config"
        "kube-config"
        "npm-config"
        "work-ecr-registry"
        "work-nuget-config"
        "victorialogs-mcp-url"
      ]
    )
    ++ checkHost "upgrade from the published system and report the result without rebooting" (
      c.system.autoUpgrade.enable
      && !c.system.autoUpgrade.allowReboot
      && !c.system.autoUpgrade.upgrade
      && lib.hasSuffix "ref=main#${host}" c.system.autoUpgrade.flake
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
      && lib.any (lib.hasSuffix "pc2mqtt --report-update-result") (
        lib.toList upgrade.serviceConfig.ExecStopPost
      )
      && mqtt.serviceConfig.LoadCredential == "config.json:${c.sops.secrets.pc2mqtt-config.path}"
      && lib.hasSuffix "queue-nixos-upgrade" mqtt.environment.PC2MQTT_UPDATE_COMMAND
      && c.systemd.paths.nixos-upgrade.pathConfig.PathExists == "/var/lib/pc2mqtt/upgrade-pending"
      && lib.any (lib.hasSuffix "/rm -f /var/lib/pc2mqtt/upgrade-pending") (
        lib.toList upgrade.serviceConfig.ExecStartPre
      )
      && mqtt.environment.PC2MQTT_CONFIG == "%d/config.json"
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
    ++ checkHost "match Dux folder handling, D-Bus activation and portal selection" (
      home.xdg.mimeApps.defaultApplications."inode/directory" == [ "dev.duxlabs.files.desktop" ]
      && !(home.xdg.dataFile ? "dbus-1/services/org.freedesktop.FileManager1.service")
      && c.programs.dux-files.enable
      && c.xdg.portal.config.niri."org.freedesktop.impl.portal.FileChooser" == "dfiles"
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
          && home.dotfiles.shell.interactiveFish
          && elem pkgs.file c.environment.systemPackages
          && lib.all (pkg: elem pkg home.home.packages) [
            pkgs.gnumake
            pkgs.patchelf
            pkgs.shellcheck
            pkgs.sqlite
            pkgs.xxd
            pkgs.xvfb-run
          ]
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
    );

  failures =
    lib.concatMap workstation [
      "framework"
      "rocket"
    ]
    ++ check "Rocket: keep state on the data SSD" (
      rocketUnits.agent-backup.Unit.ConditionPathIsMountPoint == "/media/games"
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
      !framework.services.openssh.openFirewall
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
pkgs.runCommand "module-contract-checks" { } "touch $out"

let
  sync = ../hosts/rocket/truenas-certificate.mjs;
in
{
  # Reuse Rocket's existing kubectl context and Proton Pass login. Neither
  # the NAS token nor permission to read TLS secrets is granted to a pod.
  flake.nixosModules.rocket.home-manager.users.joseph =
    { pkgs, ... }:
    {
      systemd.user.services.truenas-certificate = {
        Unit = {
          Description = "Sync the cert-manager certificate to the TrueNAS UI";
          After = [ "network-online.target" ];
        };
        Service = {
          Type = "oneshot";
          WorkingDirectory = "%h/git/iac";
          Environment = [
            "PATH=${pkgs.nodejs_24}/bin:${pkgs.kubectl}/bin:/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin"
            "npm_config_offline=true"
            "npm_config_yes=false"
          ];
          ExecStart = "${pkgs.nodejs_24}/bin/npm exec -- varlock run --filter=TRUENAS_HOST,TRUENAS_TOKEN --inject vars -- ${pkgs.nodejs_24}/bin/node ${sync}";
          UMask = "0077";
          LimitCORE = 0;
          TimeoutStartSec = "4min";
        };
      };
      systemd.user.timers.truenas-certificate = {
        Unit.Description = "Check TrueNAS certificate renewal twice daily";
        Timer = {
          OnCalendar = "*-*-* 00,12:00:00";
          Persistent = true;
          RandomizedDelaySec = "15min";
        };
        Install.WantedBy = [ "timers.target" ];
      };
    };

  perSystem =
    { pkgs, ... }:
    {
      checks.truenas-certificate =
        pkgs.runCommand "truenas-certificate-tests"
          {
            nativeBuildInputs = [
              pkgs.nodejs_24
              pkgs.openssl
            ];
          }
          ''
            mkdir -p hosts/rocket tests
            cp ${sync} hosts/rocket/truenas-certificate.mjs
            cp ${../tests/truenas-certificate.test.mjs} tests/truenas-certificate.test.mjs
            node --test tests/truenas-certificate.test.mjs
            touch "$out"
          '';
    };
}

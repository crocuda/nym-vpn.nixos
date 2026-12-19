## Secrets management
{...}: {
  flake.nixosModules.default = {
    lib,
    config,
    pkgs,
    ...
  }:
    with lib; let
      core = import ../../_nixos/packages/core.nix {
        inherit lib;
        inherit config;
        inherit pkgs;
      };
      nym-vpn-core = core.nym-vpn-core;
    in {
      imports = [
        # inputs.sops-nix.nixosModules.sops
      ];

      ## WARNING: setting secret_key here might expose it to the nix cache
      # You might want to set a systemd unit environment file to prevent this.
      sops.secrets."nym-vpn/secret" = {
        owner = "root";
        group = "root";
        mode = "0440";
        # path = "/var/lib/nymvpn/secret";
      };

      # Only on nixos generation rebuild and if sops is enabled.
      #
      # Autologin.
      # Reads the secret, connect to nym account, then delete the secret.
      systemd.services.nym-vpnd-autologin = {
        enable = config.services.nym-vpn.autoconnect.enable;
        wantedBy = ["nym-vpnd.service"];
        after = mkMerge [
          ["nym-vpnd.service"]
          (mkIf (
            (config.services.nym-vpn.account.secret.enable == true)
            # && (builtins.hasAttr "sops" options)
          ) ["sops-install-secrets.service"])
        ];
        serviceConfig = {
          Type = "oneshot";
          Restart = "on-failure";
          RestartSec = 2;

          ExecStart = with lib; let
            name = "nym-vpnd-login-script";
            text =
              ''
                set -x
                set +e
              ''
              + (
                if (config.services.nym-vpn.account.secret.enable == true)
                # && (builtins.hasAttr "sops" options)
                then
                  # Connect to account
                  ''
                    if [ -f "${config.sops.secrets."nym-vpn/secret".path}" ]; then
                      NYM_SECRET=$(cat ${config.sops.secrets."nym-vpn/secret".path})
                      NYM_SECRET=$(echo $NYM_SECRET)
                      ${nym-vpn-core}/bin/nym-vpnc account set "$NYM_SECRET"
                    fi
                  ''
                  # Delete secret
                  + ''
                    if [ -f "${config.sops.secrets."nym-vpn/secret".path}" ]; then
                      rm -rf ${config.sops.secrets."nym-vpn/secret".path}
                    fi
                  ''
                else ""
              )
              + ''
                exit 0
              '';
            script = pkgs.writeShellScriptBin name text;
          in "${script}/bin/${name}";
        };
      };

      systemd.services.nym-vpnd-autoconnect = {
        enable = config.services.nym-vpn.autoconnect.enable;

        wantedBy = ["nym-vpnd.service"];
        after = [
          "nym-vpnd.service"
          "nym-vpnd-autologin.service"
        ];

        serviceConfig = {
          Type = "oneshot";
          Restart = "on-failure";
          RestartSec = 2;

          ExecStart = let
            name = "nym-vpnd-autoconnect-script";
            text = ''
              set -x
              ${nym-vpn-core}/bin/nym-vpnc connect --wait
            '';
            script = pkgs.writeShellScriptBin name text;
          in "${script}/bin/${name}";
        };
      };
    };
}

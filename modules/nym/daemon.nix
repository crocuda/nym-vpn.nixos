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
      environment.systemPackages = with pkgs; [
        nym-vpn-core
        xdg-utils
        iproute2
        iptables
        nftables
        coreutils
      ];

      # NYM DAEMON
      systemd.services.nym-vpnd = {
        description = "nym-vpnd daemon";
        before = [
          "network-online.target"
        ];
        after = [
          "NetworkManager.service"
        ];
        wantedBy = [
          "multi-user.target"
          "NetworkManager.service"
        ];

        # Required on NixOS:
        # upstream expects these networking tools in PATH.
        # Without this block, this setup reproduced:
        #
        # Error(TunDevice)
        path =
          [
            pkgs.iproute2
            pkgs.coreutils
          ]
          ++ (
            if config.networking.nftables.enable
            then [pkgs.nftables]
            else pkgs.iptables
          );

        startLimitBurst = 6;
        startLimitIntervalSec = 24;

        serviceConfig = let
          verbosity =
            {
              "error" = "";
              "warn" = "";
              "info" = "";
              "debug" = "-v";
              "trace" = "-vv";
            }.${
              config.services.nym-vpn.logLevel
            };
        in {
          # ExecStart = "${nym-vpn-core}/bin/nym-vpnd -v run-as-service";
          ExecStart = let
            name = "nym-vpnd-run";
            text = ''
              set -x
              ${nym-vpn-core}/bin/nym-vpnd ${verbosity} run-with-args
            '';
            script = pkgs.writeShellScriptBin name text;
          in "${script}/bin/${name}";

          Restart = "always";
          RestartSec = 2;

          # Required for tunnel creation.
          AmbientCapabilities = [
            "CAP_NET_ADMIN"
            "CAP_NET_RAW"
            "CAP_NET_BIND_SERVICE"
          ];
          CapabilityBoundingSet = [
            "CAP_NET_ADMIN"
            "CAP_NET_RAW"
            "CAP_NET_BIND_SERVICE"
          ];
          NoNewPrivileges = false;
          PrivateNetwork = false;
        };
      };

      systemd.services.nym-vpnd-dns = {
        enable = config.services.nym-vpn.autoconnect.enable;

        wantedBy = ["nym-vpnd.service"];
        after = ["nym-vpnd.service"];

        serviceConfig = {
          Type = "oneshot";
          Restart = "on-failure";
          RestartSec = 2;

          ExecStart = with lib; let
            name = "nym-vpnd-set-dns-script";
            text =
              ''
                set -x

                ${nym-vpn-core}/bin/nym-vpnc lan set allow
                ${nym-vpn-core}/bin/nym-vpnc dns enable
                ${nym-vpn-core}/bin/nym-vpnc dns clear
              ''
              # Set default dns
              + ''
                IFS=$'\n'
                set -f
                DEFAULT_DNS=$(${nym-vpn-core}/bin/nym-vpnc dns get-default | tail -n +2 )
                CMDS=""
                for line in $DEFAULT_DNS; do
                  # Trim line.
                  line=$(echo $line | sed s/=/:/g | tr -d '[:space:]')

                  # Get vars
                  proto=$(echo $line | cut -sd',' -f1 | cut -d':' -f1)
                  host=$(echo $line | cut -sd',' -f1 | cut -d':' -f2)
                  port=$(echo $line | cut -sd',' -f2 | cut -d':' -f2)
                  name=$(echo $line | cut -sd',' -f3 | cut -d':' -f2)
                  query=$(echo $line | cut -sd',' -f4 | cut -d':' -f2)

                  # Build command
                  cmd="${nym-vpn-core}/bin/nym-vpnc dns set --$proto=$host:$port --hostname=$name"
                  if [[ $query ]]; then
                   cmd+=" --query=$query"
                  fi

                  # Execute command
                  eval $cmd

                done
                set +f
                unset IFS
              ''
              # Add custom list
              + (concatMapStrings
                (x: "${nym-vpn-core}/bin/nym-vpnc dns set --udp ${x}\n")
                config.services.nym-vpn.lan.nameservers);
            script = pkgs.writeShellScriptBin name text;
          in "${script}/bin/${name}";
        };
      };
    };
}

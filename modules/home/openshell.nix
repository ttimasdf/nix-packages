{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.openshell;
  daemonCfg = cfg.daemon;

  daemon = "${cfg.package}/bin/openshelld";
  hasDaemon = lib.pathExists daemon;

  endpoint = "https://${daemonCfg.bindAddress}:${toString daemonCfg.port}";
  configDir = "${config.xdg.configHome}/openshell";

  # The user manager's environment may differ from the session's, so both
  # units pin where the gateway and the CLI keep config and state.
  xdgEnvironment = [
    "XDG_CONFIG_HOME=${config.xdg.configHome}"
    "XDG_STATE_HOME=${config.xdg.stateHome}"
    "XDG_DATA_HOME=${config.xdg.dataHome}"
  ];

  # Registers the local gateway with the CLI once it listens, the way the
  # upstream installer does after starting the service. The registration also
  # makes this gateway the active one.
  register = pkgs.writeShellApplication {
    name = "openshell-register-gateway";
    runtimeInputs = [ cfg.package ];
    text = ''
      endpoint="$1"
      name="$2"
      timeout="$3"

      if [[ -e "$XDG_CONFIG_HOME/openshell/gateways/$name/metadata.json" ]]; then
        echo "gateway '$name' is already registered" >&2
        exit 0
      fi

      host="''${endpoint#*://}"
      host="''${host%%:*}"
      port="''${endpoint##*:}"

      # The gateway writes its TLS files before it starts listening.
      for ((i = 0; i < timeout; i++)); do
        if (exec 3<>"/dev/tcp/$host/$port") 2>/dev/null; then
          exec openshell gateway add "$endpoint" --local --name "$name"
        fi
        sleep 1
      done

      echo "gateway did not listen on $host:$port within $timeout s" >&2
      exit 1
    '';
  };
in
{
  options.programs.openshell = {
    enable = lib.mkEnableOption "OpenShell";

    package = lib.mkPackageOption pkgs "openshell-bin" { };

    daemon = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Run the local {command}`openshelld` gateway as a systemd user
          service, plus a oneshot unit that registers it with the CLI.
          Requires a package that ships {command}`openshelld`.
        '';
      };

      name = lib.mkOption {
        type = lib.types.str;
        default = "openshell";
        description = ''
          Operator name of the gateway, passed as {option}`--name` and used
          as the CLI registration name.
        '';
      };

      bindAddress = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = "Address the gateway listener binds to.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 17670;
        description = "Port the gateway listener binds to.";
      };

      environmentFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        example = "/etc/openshell/gateway.env";
        description = ''
          Optional environment file read before every gateway command, as the
          upstream unit does with {file}`~/.config/openshell/gateway.env`.
          Use it for variables such as {env}`OPENSHELL_SANDBOX_RUNTIME_IMAGE`.
        '';
      };

      register = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Register the local gateway with the CLI and make it the active
          gateway. Turn this off to keep an existing active gateway.
        '';
      };

      registerTimeout = lib.mkOption {
        type = lib.types.ints.positive;
        default = 60;
        description = "Seconds to wait for the gateway to listen before registering it.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !daemonCfg.enable || hasDaemon;
        message = ''
          programs.openshell.daemon.enable needs `openshelld`, which
          ${cfg.package.name} does not ship. Build it with `withDaemon = true`.
        '';
      }
    ];

    home.packages = [ cfg.package ];

    systemd.user.services = lib.mkIf (daemonCfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
      openshelld = {
        Unit = {
          Description = "OpenShell daemon";
          Documentation = "https://github.com/ai-openshell/desktop";
        };

        Service = {
          # Drop-in configs under ~/.config/openshell/gateway.d.
          ConfigurationDirectory = "openshell/gateway.d";
          ConfigurationDirectoryMode = "0700";
          Environment = xdgEnvironment;
          EnvironmentFile = lib.optional (daemonCfg.environmentFile != null) "-${daemonCfg.environmentFile}";
          ExecStart = lib.concatStringsSep " " [
            daemon
            "--config ${cfg.package}/etc/openshell/gateway.toml"
            "--config-dir ${configDir}/gateway.d"
            "--name ${daemonCfg.name}"
            "--bind-address ${daemonCfg.bindAddress}"
            "--port ${toString daemonCfg.port}"
          ];
          Restart = "on-failure";
        };

        Install.WantedBy = [ "default.target" ];
      };

      openshelld-register = lib.mkIf daemonCfg.register {
        Unit = {
          Description = "Register the local OpenShell gateway with the CLI";
          After = [ "openshelld.service" ];
          Requires = [ "openshelld.service" ];
          PartOf = [ "openshelld.service" ];
        };

        Service = {
          Type = "oneshot";
          Environment = xdgEnvironment;
          ExecStart = "${lib.getExe register} ${endpoint} ${daemonCfg.name} ${toString daemonCfg.registerTimeout}";
          RemainAfterExit = true;
        };

        Install.WantedBy = [ "default.target" ];
      };
    };
  };
}

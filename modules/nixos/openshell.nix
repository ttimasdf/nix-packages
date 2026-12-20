{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.openshell;
in
{
  options.programs.openshell = {
    enable = lib.mkEnableOption "OpenShell";

    package = lib.mkPackageOption pkgs "openshell-bin" { };
  };

  # OpenShell runs its gateway as a per-user service; use the Home Manager
  # module for that. This module only puts the package on PATH.
  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ cfg.package ];
  };
}

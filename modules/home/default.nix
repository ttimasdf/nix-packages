let
  modules = {
    ida-pro = ./ida-pro.nix;
    openshell = ./openshell.nix;
  };
in
modules
// {
  all = {
    imports = builtins.attrValues modules;
  };
}

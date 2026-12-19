_final: prev:
let
  findPatches = (import ../../lib/rabit-lib.nix { inherit (prev) lib; }).findPatches;
in
{
  kdePackages = prev.kdePackages.overrideScope (
    _kdeFinal: kdePrev: {
      kscreen = kdePrev.kscreen.overrideAttrs (oldAttrs: {
        patches = (oldAttrs.patches or [ ]) ++ (findPatches ./patches);
        postInstall = (oldAttrs.postInstall or "") + ''
          for theme in breeze breeze-dark; do
            for size in 48 64 128; do
              install -Dm644 ${./icons}/$theme/applets/$size/osd-extend-up.svg \
                "$out/share/icons/$theme/applets/$size/osd-extend-up.svg"
            done
          done
        '';
      });
    }
  );
}

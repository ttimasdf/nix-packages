{
  lib,
  stdenv,
  fetchurl,
  binutils,
  glibc,
  autoPatchelfHook,
  # Install the `openshelld` gateway with its runtime payload.
  withDaemon ? true,
  # Install the standalone `openshell-prover` policy checker.
  withProver ? true,
}:

let
  release = lib.importJSON ./releases.json;
  system = stdenv.hostPlatform.system;

  entry = release.packages.assets.${system} or null;
  # The CLI and gateway ship as a Debian package; the prover as a static musl tarball.
  package =
    if entry == null then
      throw "openshell-bin: no ${release.packages.version} package for ${system}"
    else
      fetchurl {
        url = "https://github.com/ai-openshell/packages/releases/download/${release.packages.tag}/${entry.asset}";
        inherit (entry) hash;
      };

  proverEntry = release.prover.assets.${system} or null;
  prover =
    if proverEntry == null then
      throw "openshell-bin: no openshell-prover ${release.prover.version} release for ${system}"
    else
      fetchurl {
        url = "https://github.com/ai-openshell/openshell/releases/download/${release.prover.tag}/${proverEntry.asset}";
        inherit (proverEntry) hash;
      };
in
stdenv.mkDerivation (finalAttrs: {
  pname = "openshell-bin";
  inherit (release.packages) version;

  srcs = [ package ] ++ lib.optional withProver prover;

  nativeBuildInputs = lib.optionals stdenv.hostPlatform.isLinux [
    binutils # ar
    autoPatchelfHook
  ];
  # `openshell` needs libc, libgcc_s and libm; `openshelld` additionally libstdc++.
  buildInputs = lib.optionals stdenv.hostPlatform.isLinux [
    glibc
    stdenv.cc.cc.lib
  ];

  # The .deb is a plain ar archive; extract its payload without installing it.
  # The prover tarball holds the bare `openshell-prover` binary.
  sourceRoot = "root";

  unpackPhase = ''
    runHook preUnpack

    mkdir -p "$sourceRoot"
    for archive in $srcs; do
      case "$archive" in
        *.deb)
          ar x "$archive"
          tar -xf data.tar.* -C "$sourceRoot"
          ;;
        *.tar.gz)
          tar -xf "$archive" -C "$sourceRoot"
          ;;
        *)
          fail "unexpected source archive: $archive"
          ;;
      esac
    done

    runHook postUnpack
  '';

  # Prebuilt release binaries; nothing to build.
  dontBuild = true;
  dontStrip = true; # preserve prebuilt symbols as shipped
  doInstallCheck = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 usr/bin/openshell "$out/bin/openshell"
  ''
  + lib.optionalString withDaemon ''
    install -Dm755 usr/bin/openshelld "$out/bin/openshelld"
    install -Dm755 usr/lib/openshell/openshell-sandbox "$out/lib/openshell/openshell-sandbox"
    install -Dm644 usr/lib/openshell/vm-kernel "$out/lib/openshell/vm-kernel"

    # The packaged gateway.toml points at the Debian paths of the runtime payload.
    substituteInPlace etc/openshell/gateway.toml \
      --replace-fail "/usr/lib/openshell" "$out/lib/openshell"
    install -Dm644 etc/openshell/gateway.toml "$out/etc/openshell/gateway.toml"
  ''
  + lib.optionalString withProver ''
    install -Dm755 openshell-prover "$out/bin/openshell-prover"
  ''
  + ''
    runHook postInstall
  '';

  # Every installed executable reports "<name> <version>". The prover follows
  # its own upstream release, which may lag behind the CLI and gateway.
  installCheckPhase = ''
    runHook preInstallCheck

    for bin in "$out"/bin/*; do
      actual="$("$bin" --version)"
      case "''${bin##*/}" in
        openshell-prover) want="${release.prover.version}" ;;
        *) want="${finalAttrs.version}" ;;
      esac
      grep -qF "$want" <<<"$actual" \
        || fail "expected $want in '$actual' from $bin"
    done

    runHook postInstallCheck
  '';

  passthru = {
    components = {
      daemon = withDaemon;
      prover = withProver;
    };
    updateScript = ./update.sh;
  };

  meta = {
    description = "Prebuilt OpenShell CLI, openshelld gateway and policy prover from official releases — the safe, private runtime for autonomous AI agents";
    homepage = "https://docs.nvidia.com/openshell/index.html";
    changelog = "https://github.com/ai-openshell/packages/releases/tag/${release.packages.tag}";
    license = lib.licenses.asl20;
    maintainers = [ ];
    mainProgram = "openshell";
    platforms = builtins.attrNames release.packages.assets;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})

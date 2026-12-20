# OpenShell (prebuilt binaries)

`pkgs.openshell-bin` packages the official OpenShell CLI and `openshelld`
gateway from the upstream Debian package.

## Why

The nixpkgs `openshell` package builds from source and stays at 0.0.116, with
its last version bump on 2026-08-31. Upstream has since moved to
`ai-openshell/openshell` and publishes its releases as prebuilt binaries.

## Upstream layout

From OpenShell 0.1.14 the gateway and the compute drivers are one program:

- `openshell` is the CLI.
- `openshelld` is the gateway with the Docker, Podman and VM compute drivers
  linked in. Without a driver a gateway cannot create sandboxes, which is why
  the 0.1.13 release tarballs (CLI, `openshell-gateway`, `openshell-prover`)
  are not enough on their own.
- `openshell-sandbox` and `vm-kernel` are the runtime payload the drivers
  install into a sandbox.

The CLI and `openshelld` ship in the `.deb` and `.rpm` packages of
[`ai-openshell/packages`](https://github.com/ai-openshell/packages). This
package repackages that `.deb` instead of installing it.

## Components

The CLI is always installed. `callPackage` booleans control the rest:

| Parameter | Installs | Default |
|---|---|---|
| `withDaemon` | `bin/openshelld`, `lib/openshell/openshell-sandbox`, `lib/openshell/vm-kernel`, `etc/openshell/gateway.toml` | `true` |
| `withProver` | `bin/openshell-prover` | `true` |

`passthru.components` reports the resolved flags under `daemon` and `prover`.
`gateway.toml` is the upstream default config with its `/usr/lib/openshell`
paths rewritten to the ones in `$out`.

The prover comes from a different release than the CLI and gateway, so its
version can differ from the package version. `releases.json` records both;
`openshell-prover --version` prints the prover's own version.

## Source / platform assumptions

- `openshell_amd64.deb` and `openshell_arm64.deb` from a release of
  `ai-openshell/packages`, hash-pinned in `releases.json` together with the
  release tag and version.
- `openshell-prover-<target>.tar.gz` from a release of
  `ai-openshell/openshell`, hash-pinned in the same file.
- x86_64-linux and aarch64-linux. Upstream publishes no macOS package for
  `openshelld`, and `meta.platforms` lists Linux only.
- `openshell` and `openshelld` are dynamically linked (glibc, libgcc_s, libm
  and, for `openshelld`, libstdc++) and are patched with `autoPatchelfHook`.
  `openshell-prover` is a static-pie musl build.
- Upstream-built (binaryNativeCode).

## Use

Overlay (`known-rabbit-packages.overlays.default`) then reference
`pkgs.openshell-bin`, or consume the flake output directly. The package does
not replace `pkgs.openshell`.

```nix
pkgs.openshell-bin                                   # CLI + gateway + prover
pkgs.openshell-bin.override { withDaemon = false; }  # CLI + prover
pkgs.openshell-bin.override { withProver = false; }  # CLI + gateway
```

### Modules

- `known-rabbit-packages.homeModules.openshell` (`programs.openshell`) puts the
  package on the user's PATH and, with `programs.openshell.daemon.enable`,
  runs `openshelld` as a systemd user service and registers it with the CLI.
- `known-rabbit-packages.nixosModules.openshell` (`programs.openshell`) puts
  the package on the system PATH. The gateway runs per user; use the Home
  Manager module for it.

### OpenClaw

The `@openclaw/openshell-sandbox` plugin calls the `openshell` CLI only
(`sandbox create/get/delete/ssh-config`). Either put `openshell` on `PATH` or
point `plugins.entries.openshell.config.command` at the binary.

The gateway picks a compute driver automatically (Kubernetes, then Podman,
then Docker). To use microVMs or pin one, add a drop-in file under
`~/.config/openshell/gateway.d/`; see
[Sandbox runtimes](https://docs.nvidia.com/openshell/latest/how-it-works/sandboxes/runtimes).
The container runtime, its socket permissions and `/dev/kvm` access are
outside this package.

## Updating

`update.sh` regenerates `releases.json`. Without arguments it follows the
newest stable release of `ai-openshell/packages` for the CLI and gateway,
falling back to the rolling `prereleases` tag when there is none, and the
newest stable release of `ai-openshell/openshell` for the prover. Pass one or
two tags to pin either release. It reads the package version from
`debian/control` and prints a note when the prover version differs from it.

```shell
./update.sh
./update.sh prereleases
./update.sh v0.1.14 v0.1.14
```

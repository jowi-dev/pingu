{
  description = "pingu: a notification daemon and CLI for Claude Code, tskmstr, and other tools";

  inputs = {
    # Today this input supplies only `lib`. Non-Swift tools that later
    # tickets add come from here, so they can move without moving Swift.
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Swift comes from its own pinned nixpkgs input. The package and the dev
    # shell also take their stdenv, mkShell, and helper scripts from this
    # input. Update it with:
    #   nix flake update nixpkgs-swift
    nixpkgs-swift.url = "github:NixOS/nixpkgs/f13cc2263db2091fb4650f8029eb334455cbde33";
  };

  outputs =
    { self, nixpkgs, nixpkgs-swift }:
    let
      systems = [ "aarch64-darwin" "x86_64-linux" "aarch64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f system);

      # The Linux systems build the same CLI and daemon. The overlay, sounds,
      # and launchd agent in PinguMac exist only on macOS.
      # The dev shell and the package both take Swift from this set, so they
      # always build with the same compiler. Foundation and XCTest ship inside
      # this Swift SDK, so they are not listed as separate inputs.
      swiftFor = system: (pkgsSwiftFor system).swiftPackages;
      pkgsSwiftFor = system: import nixpkgs-swift {
        inherit system;
        overlays = [ swiftTestingOverlay ];
      };

      # nixpkgs builds swift-testing's macro plugin (libTestingMacros) through a
      # nested CMake project that never receives the compiler target, so the
      # plugin is built for the SDK's macOS version (26) instead of the
      # platform minimum (14). The plugin then fails to load on older macOS and
      # every @Test macro fails to expand. Passing the target to the nested
      # project builds the plugin for the platform minimum.
      swiftTestingOverlay = final: prev: {
        swiftPackages = prev.swiftPackages.overrideScope (
          sfinal: sprev: {
            swift-testing = sprev.swift-testing.overrideAttrs (old: {
              preConfigure = (old.preConfigure or "") + ''
                appendToVar cmakeFlags "-DSwiftTesting_MACRO_Swift_FLAGS=-target ${final.stdenv.hostPlatform.swift.triple} -module-cache-path $NIX_BUILD_TOP/module-cache"
              '';
            });
          }
        );
      };
    in
    {
      packages = forAllSystems (
        system:
        let
          swiftPackages = swiftFor system;
        in
        {
          default = self.packages.${system}.pingu;
          pingu = swiftPackages.stdenv.mkDerivation {
            pname = "pingu";
            version = "0.1.0";
            src = self;

            nativeBuildInputs = [
              swiftPackages.swift
              swiftPackages.swiftpm
            ];

            installPhase = ''
              runHook preInstall
              binPath="$(swiftpmBinPath)"
              install -Dm755 "$binPath/pingu" "$out/bin/pingu"
              install -Dm755 "$binPath/pingud" "$out/bin/pingud"
              runHook postInstall
            '';

            meta = {
              description = "Notification daemon and CLI for Claude Code and other tools";
              license = nixpkgs.lib.licenses.mit;
              platforms = systems;
              mainProgram = "pingu";
            };
          };
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = pkgsSwiftFor system;
          swiftPackages = swiftFor system;
          mkShell = pkgs.mkShell.override { inherit (swiftPackages) stdenv; };

          # The Nix Apple SDK has no XCTest framework, so `swift test` fails
          # with "XCTest not available" before it runs any test. The tests use
          # swift-testing instead. This wrapper adds --disable-xctest to
          # `swift test` unless the caller already chose an XCTest flag, and
          # passes every other command through unchanged.
          #
          # On Linux, swift-testing records a backtrace each time Swift code
          # throws. When a cancelled Task.sleep throws on a Dispatch worker
          # thread, libgcc's unwinder crashes with SIGSEGV and takes the
          # test runner down. The wrapper turns that recording off on Linux.
          swiftWrapper = pkgs.writeShellScriptBin "swift" ''
            ${pkgs.lib.optionalString pkgs.stdenv.hostPlatform.isLinux "export SWT_SWIFT_ERROR_BACKTRACING_ENABLED=0"}
            real=${swiftPackages.swift}/bin/swift
            if [ "''${1-}" = test ]; then
              case " $* " in
                *" --disable-xctest "* | *" --enable-xctest "*) ;;
                *) shift; exec "$real" test --disable-xctest "$@" ;;
              esac
            fi
            exec "$real" "$@"
          '';
        in
        {
          default = mkShell {
            packages = [
              swiftWrapper
              swiftPackages.swift
              swiftPackages.swiftpm
            ];
          };
        }
      );
    };
}

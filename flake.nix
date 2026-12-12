{
  description = "Scary Ractors and Nice Sprites - a Ractor-parallel bunnymark in plain Ruby";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      # The repo pins Ruby 4.1.0-preview2 (needed for its ractor-port messaging).
      # Nixpkgs tracks stable Rubies only, so this uses the newest one available
      # (4.0.x); the test suite passes on it.
      rubyFor = pkgs: pkgs.ruby_4_0;

      bunnymarkFor =
        pkgs:
        let
          ruby = rubyFor pkgs;
        in
        pkgs.stdenvNoCC.mkDerivation {
          pname = "bunnymark";
          version = "unstable-${self.shortRev or "dirty"}";

          src = ./.;

          nativeBuildInputs = [ pkgs.makeWrapper ];

          installPhase = ''
            runHook preInstall

            mkdir -p $out/libexec/bunnymark $out/bin
            cp -r bin lib LICENSE $out/libexec/bunnymark/

            # Keep the wrapper hermetic: without this, RubyGems prefers gems in
            # the user's ~/.local/share/gem (e.g. an io-console built against a
            # different Ruby) over this Ruby's bundled stdlib.
            makeWrapper ${ruby}/bin/ruby $out/bin/bunnymark \
              --add-flags "$out/libexec/bunnymark/bin/bunnymark" \
              --set GEM_HOME "$out/libexec/bunnymark/gems" \
              --set GEM_PATH "$out/libexec/bunnymark/gems"

            runHook postInstall
          '';

          meta = {
            description = "Ractor-parallel bunnymark sprite benchmark in plain Ruby";
            homepage = "https://github.com/thomasbreland/scary-ractors-and-nice-sprites";
            license = nixpkgs.lib.licenses.mit;
            mainProgram = "bunnymark";
            platforms = systems;
          };
        };
    in
    {
      packages = forAllSystems (pkgs: {
        default = bunnymarkFor pkgs;
        bunnymark = bunnymarkFor pkgs;
      });

      apps = forAllSystems (pkgs: {
        default = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/bunnymark";
        };
      });

      checks = forAllSystems (pkgs: {
        tests =
          pkgs.runCommand "bunnymark-tests"
            {
              nativeBuildInputs = [ (rubyFor pkgs) ];
            }
            ''
              cp -r ${self} source
              chmod -R u+w source
              cd source
              ruby test/run.rb
              touch $out
            '';
      });

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [
            (rubyFor pkgs)
            pkgs.nixfmt
            # Gosu builds its native extension from source; without these the
            # `gem install gosu` in the shellHook hint fails in extconf/make.
            pkgs.pkg-config
            pkgs.sdl3
            pkgs.fontconfig
            pkgs.freetype
            pkgs.libGL
            pkgs.expat
          ];

          shellHook = ''
            # Isolate RubyGems from the host: a stale user gem (e.g. io-console)
            # built for another Ruby will otherwise shadow this Ruby's stdlib.
            # `gem install gosu` lands here instead of in your global gem dir.
            export GEM_HOME="$PWD/.gems"
            export GEM_PATH="$PWD/.gems"
            export PATH="$GEM_HOME/bin:$PATH"
            mkdir -p "$GEM_HOME"

            echo "bunnymark dev shell: $(ruby -v)"
            echo "  bin/bunnymark bench --mode ractors --sprites 100000 --seconds 5"
            echo "  ruby test/run.rb"
            echo "The Gosu window renderer is optional; 'gem install gosu' needs"
            echo "SDL3/fontconfig/freetype dev headers available to pkg-config."
          '';
        };
      });

      formatter = forAllSystems (pkgs: pkgs.nixfmt);
    };
}

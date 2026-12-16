{
  description = "Whisper Dictation - Acqua Voice-like local speech-to-text for NixOS";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};

        python = pkgs.python312;
        pythonEnv = python.withPackages (ps: with ps; [
          evdev           # Keyboard event monitoring
          pygobject3      # GTK bindings for UI
          pyaudio         # Audio recording
          numpy           # Audio processing
          scipy           # Signal processing
          pyyaml          # YAML configuration
        ]);

        # Typelibs needed by `from gi.repository import GLib, Gtk`. The Gtk-4.0
        # typelib transitively requires Graphene, Pango, GdkPixbuf and HarfBuzz,
        # whose .typelib files live in their own packages, not in gtk4's.
        # Note: pango/glib are multi-output derivations whose default string
        # coercion picks the typelib-less "bin" output, hence the explicit ".out".
        gi-typelib-path = pkgs.lib.makeSearchPath "lib/girepository-1.0" [
          pkgs.gobject-introspection
          pkgs.gtk4
          pkgs.graphene
          pkgs.pango.out
          pkgs.gdk-pixbuf
          pkgs.harfbuzz
          pkgs.glib.out
        ];

        # Build whisper-dictation against a given whisper.cpp package.
        # GPU acceleration comes entirely from the whisper-cli binary, so
        # swapping the whisper-cpp package is all it takes (see README,
        # "GPU acceleration").
        mkWhisperDictation = whisperCpp: pkgs.stdenv.mkDerivation {
          pname = "whisper-dictation";
          version = "0.1.0";

          src = ./.;

          nativeBuildInputs = [ pkgs.makeWrapper ];

          buildInputs = [
            pythonEnv
            whisperCpp
            pkgs.ffmpeg
            pkgs.ydotool
            pkgs.libnotify
            pkgs.gtk4
            pkgs.gobject-introspection
          ];

          installPhase = ''
            mkdir -p $out/bin
            mkdir -p $out/lib/whisper-dictation

            # Copy Python source
            cp -r src/whisper_dictation $out/lib/whisper-dictation/

            # Create wrapper script
            makeWrapper ${pythonEnv}/bin/python3 $out/bin/whisper-dictation \
              --add-flags "-m whisper_dictation" \
              --set PYTHONPATH "$out/lib/whisper-dictation" \
              --prefix PATH : ${pkgs.lib.makeBinPath [
                whisperCpp
                pkgs.ffmpeg
                pkgs.ydotool
                pkgs.libnotify
              ]} \
              --prefix GI_TYPELIB_PATH : "${gi-typelib-path}"

            # Copy systemd service
            mkdir -p $out/lib/systemd/user
            cp systemd/whisper-dictation.service $out/lib/systemd/user/
          '';

          meta = with pkgs.lib; {
            description = "Local speech-to-text dictation with push-to-talk for NixOS";
            homepage = "https://github.com/jacopone/whisper-dictation";
            license = licenses.mit;
            platforms = platforms.linux;
          };
        };

        whisper-dictation = mkWhisperDictation pkgs.whisper-cpp;

      in {
        packages = {
          default = whisper-dictation;
          whisper-dictation = whisper-dictation;
          # GPU-accelerated variant (Vulkan works on most GPUs, no unfree deps).
          # For CUDA/ROCm, use lib.mkWhisperDictation — see README, "GPU acceleration".
          whisper-dictation-vulkan = mkWhisperDictation pkgs.whisper-cpp-vulkan;
        };

        # Build against a custom whisper.cpp package, e.g. a CUDA or ROCm build.
        lib = { inherit mkWhisperDictation; };

        apps.default = {
          type = "app";
          program = "${whisper-dictation}/bin/whisper-dictation";
        };

        devShells.default = pkgs.mkShell {
          buildInputs = [
            pythonEnv
            pkgs.whisper-cpp
            pkgs.ffmpeg
            pkgs.ydotool
            pkgs.libnotify
            pkgs.gtk4
            pkgs.gobject-introspection

            # Development tools
            python.pkgs.pytest
            python.pkgs.black
            python.pkgs.ruff
          ];

          shellHook = ''
            echo "🎤 Whisper Dictation Development Environment"
            echo "Run: python -m whisper_dictation.daemon"
            export GI_TYPELIB_PATH="${gi-typelib-path}"
          '';
        };
      }
    );
}

{
  rustPlatform,
  fetchurl,
  fetchFromGitHub,
  self,
  fetchPnpmDeps,
  pnpmConfigHook,
  pnpm_11,
  nodejs,
  pkg-config,
  python3,
  clang,
  llvmPackages,
  wrapGAppsHook3,
  webkitgtk_4_1,
  gtk3,
  libsoup_3,
  openssl,
  libx11,
  gst_all_1,
  cacert,
  gsettings-desktop-schemas,
  stdenv,
  stdenvNoCC,
  makeWrapper,
  lib,

  # Tauri v2 CLI tooling — provides the build & install hooks
  cargo-tauri,
}:

let
  pname = "cephalon-kronos";
  version = self.shortRev or "dirty";

  pnpmDeps = fetchPnpmDeps {
    src = self;
    pname = "${pname}-${version}";
    hash = "sha256-ii+IYqgMdLPBNAdCOiAvNfc4/1xEqYROSA0lQ1ACzN8=";
    fetcherVersion = 4;
    pnpm = pnpm_11;
  };

  # The lib/soup git submodule (calamity-inc/Soup) is not included in the flake
  # source, so we fetch it separately for the C++ warframe-api-helper build.
  soupLib = fetchFromGitHub {
    owner = "calamity-inc";
    repo = "Soup";
    rev = "4da79facbbf7c229c773939dcc05b79c1b972985";
    hash = "sha256-ra7zOlvcfyrk20zJrdj3OzJX9W6dni3fN8ScnPja8Aw=";
  };

  # The upstream does not ship src-tauri/Cargo.lock (it is in .gitignore).
  # fetchCargoVendor needs it, so we inject a pre-generated copy. The lockfile
  # was produced by `cargo generate-lockfile` against the master branch and is
  # updated whenever the Rust dependency set changes.
  cargoLockFile = ./Cargo.lock;

  # ocr-rs v2.3.x tries to download a prebuilt MNN library at build time.
  # We pre-fetch it and inject it into the cargo vendor directory.
  mnnPrebuilt = fetchurl {
    url = "https://github.com/zibo-chen/MNN-Prebuilds/releases/download/dev/mnn-dev-linux-x86_64.tar.gz";
    hash = "sha256-2hJ7OV+nD4jPCjl8E3R/F4cGQNZtSdkXb7gEuGobYLI=";
    name = "mnn-dev-linux-x86_64.tar.gz";
  };

  srcWithCargoLock = stdenvNoCC.mkDerivation {
    name = "${pname}-${version}-source";
    src = self;
    inherit cargoLockFile;
    phases = [
      "unpackPhase"
      "buildPhase"
      "installPhase"
    ];
    buildPhase = ''
      cp "$cargoLockFile" src-tauri/Cargo.lock
    '';
    installPhase = ''
      cp -r . "$out"
    '';
  };

  cargoDeps = rustPlatform.fetchCargoVendor {
    src = srcWithCargoLock;
    pname = "${pname}-${version}";
    cargoRoot = "src-tauri";
    hash = "sha256-Tx2Mh+YeAg0gA7ed+FxL/4JCDV1/lAfBAMclCJ3aVr8=";
  };
in
stdenv.mkDerivation (finalAttrs: {
  inherit pname version;
  src = srcWithCargoLock;

  patches = [ ];

  # ocr-rs build.rs downloads a prebuilt MNN library at compile time.
  # We inject it manually into the cargo vendor directory instead.
  postPatch = ''
    # Inject prebuilt MNN library for ocr-rs
    targetDir="$NIX_BUILD_TOP/cargo-deps-vendor/source-registry-0/ocr-rs-2.3.2/3rd_party/prebuilt"
    mkdir -p "$targetDir"
    # ocr-rs 2.3.2 checks for an already-extracted directory tree (lib/ + include/)
    # under 3rd_party/prebuilt/<asset_name>/, unlike 2.3.0 which loaded the .tar.gz directly.
    tar xzf "${mnnPrebuilt}" -C "$targetDir"

    # Patch xcap v0.4.1 to replace .expect() with proper error handling
    # (wlroots_screenshot crashes on Hyprland when from_raw fails)
    patch -p1 -d "$NIX_BUILD_TOP/cargo-deps-vendor/source-registry-0/xcap-0.4.1" < ${./patches/xcap-fix-from-raw-expect.patch}
  '';

  inherit pnpmDeps cargoDeps;
  cargoRoot = "src-tauri";
  buildAndTestSubdir = "src-tauri";

  nativeBuildInputs = [
    pnpm_11
    pnpmConfigHook
    nodejs
    pkg-config
    python3
    clang
    llvmPackages.libclang
    rustPlatform.cargoSetupHook
    cargo-tauri.hook
    wrapGAppsHook3
    makeWrapper
  ];

  # bindgen (used by ocr-rs) needs libclang.so at build time.
  LIBCLANG_PATH = "${llvmPackages.libclang.lib}/lib";

  buildInputs = [
    webkitgtk_4_1
    gtk3
    libsoup_3
    openssl
    libx11
    gst_all_1.gstreamer
    gst_all_1.gst-plugins-base
    gst_all_1.gst-plugins-good
    cacert
    gsettings-desktop-schemas
    stdenv.cc.cc.lib
  ];

  # The C++ warframe-api-helper must be compiled before the Tauri build.
  # preBuild runs from the project root (before buildAndTestSubdir pushd).
  preBuild = ''
    # 1. Compile the C++ helper binary
    export SOUP_DIR="${soupLib}"
    pushd helpers
    bash build_linux.sh
    popd

    # 2. Create a placeholder Warframe-Exporter-CLI so the Tauri resource glob
    #    in tauri.linux.conf.json ("data/bin/Warframe-Exporter-CLI*") matches.
    #    Resources in Tauri configs are resolved relative to the Tauri project
    #    directory (src-tauri/).
    #    The app will attempt to replace this at runtime with a real download.
    mkdir -p src-tauri/data/bin
    echo '#!/bin/sh' > src-tauri/data/bin/Warframe-Exporter-CLI
    echo 'echo "Placeholder: install Warframe-Exporter-CLI to use this feature"' >> src-tauri/data/bin/Warframe-Exporter-CLI
    chmod +x src-tauri/data/bin/Warframe-Exporter-CLI
  '';

  # ── Post-install wrapper ─────────────────────────────────────────────────────
  # Adds runtime environment variables that wrapGAppsHook3 does not set:
  #   • WEBKIT_DISABLE_DMABUF_RENDERER — avoids rendering issues on Wayland
  #   • SSL_CERT_FILE / NIX_SSL_CERT_FILE — CA cert bundle for HTTPS
  #   • APPIMAGE — writable data-root path (the app uses this to resolve
  #     get_data_root() — see src-tauri source)
  #
  # Note: APPDIR is intentionally omitted.  Tauri v2 resolves resources via
  # dirname(exe)/../lib/<identifier>/, which works correctly for Nix store
  # paths without an explicit APPDIR.
  #
  # Note: GST_PLUGIN_SYSTEM_PATH is omitted.  From-source builds link against
  # system GStreamer, which auto-discovers plugins from its own install path.
  # The cargoTauriFixupHook adds GST_PLUGIN_SYSTEM_PATH_1_0 for the
  # tauri-asset-gst-plugin (asset:// protocol handler).
  preFixup = ''
    gappsWrapperArgs+=(
      --set RUST_BACKTRACE 1
      --set-default WEBKIT_DISABLE_DMABUF_RENDERER 1
      --set SSL_CERT_FILE "${cacert}/etc/ssl/certs/ca-bundle.crt"
      --set NIX_SSL_CERT_FILE "${cacert}/etc/ssl/certs/ca-bundle.crt"
      --run 'mkdir -p "''${XDG_DATA_HOME:-$HOME/.local/share}/cephalon-kronos"'
      --run 'export APPIMAGE="''${XDG_DATA_HOME:-$HOME/.local/share}/cephalon-kronos/cephalon-kronos.AppImage"'
    )
  '';

  meta = {
    description = "Open-source Warframe companion app with inventory, relic, and mastery tracking";
    longDescription = ''
      Cephalon Kronos is an open-source desktop companion for Warframe built with
      React, Rust, and Tauri. It automatically tracks your inventory, relics, rivens,
      and mastery progress while providing world-state data and personal tools.
    '';
    homepage = "https://glowseeker.github.io/cephalon-kronos/";
    license = lib.licenses.mit;
    mainProgram = "cephalon-kronos";
    platforms = [ "x86_64-linux" ];
    maintainers = with lib.maintainers; [ ];
  };
})

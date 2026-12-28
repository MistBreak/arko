{
  release,
  lib,
  stdenvNoCC,
  stdenv,
  fetchurl,
  writeShellScript,
  autoPatchelfHook,
  wrapGAppsHook3,
  desktop-file-utils,
  alsa-lib,
  at-spi2-core,
  cairo,
  coreutils,
  cups,
  dbus,
  expat,
  fontconfig,
  glib,
  gnugrep,
  gsettings-desktop-schemas,
  gtk3,
  gtk4,
  libdrm,
  libgbm,
  libglvnd,
  libpulseaudio,
  libsecret,
  libva,
  libx11,
  libxcb,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxkbcommon,
  libxrandr,
  nspr,
  nss,
  pango,
  pipewire,
  qt6,
  systemdLibs,
  vulkan-loader,
  xdg-utils,
}:
let
  cpu = if stdenvNoCC.hostPlatform.isAarch64 then "arm64" else "x64";
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "arko";
  inherit (release) version;

  src = fetchurl {
    url = "https://github.com/MistBreak/arko/releases/download/v${finalAttrs.version}/Arko-${finalAttrs.version}-linux-${cpu}.tar.xz";
    inherit (release) hash;
  };

  nativeBuildInputs = [
    autoPatchelfHook
    wrapGAppsHook3
    qt6.wrapQtAppsHook
    desktop-file-utils
  ];

  buildInputs = [
    alsa-lib
    at-spi2-core
    cairo
    cups
    dbus
    expat
    glib
    gsettings-desktop-schemas
    gtk3
    libgbm
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxkbcommon
    libxrandr
    nspr
    nss
    pango
    qt6.qtbase
    qt6.qtwayland
    stdenv.cc.cc.lib
    systemdLibs
  ];

  runtimeDependencies = map lib.getLib [
    fontconfig
    gtk3
    gtk4
    libdrm
    libglvnd
    libpulseaudio
    libsecret
    libva
    pipewire
  ];

  appendRunpaths = [ "${lib.getLib vulkan-loader}/lib" ];

  dontStrip = true;
  dontAutoPatchelf = true;
  dontWrapGApps = true;
  dontWrapQtApps = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bin" "$out/share" "$out/lib/arko-cli/current"
    cp -r share/{applications,icons} "$out/share/"
    cp -r lib/arko "$out/lib/"
    cd "$out/lib/arko"
    tar -xzf cli/arko-cli-${finalAttrs.version}-linux-${cpu}.tar.gz \
      --strip-components=1 -C "$out/lib/arko-cli/current"
    ln -s "$out/lib/arko-cli/current/bin/arko" "$out/bin/arko-cli"
    rm -r cli chrome-sandbox libqt5_shim.so arko-update-verify
    ln -sf ${writeShellScript "arko-update" ''
      [ "$#" -eq 1 ] && [ "$1" = kind ] || exit 1
      echo managed
    ''} arko-update
    echo nix > package-manager
    ln -sfn ${lib.getLib vulkan-loader}/lib/libvulkan.so.1 libvulkan.so.1
    substituteInPlace "$out"/share/applications/*.desktop \
      --replace-fail "Exec=arko " "Exec=$out/bin/arko "
    runHook postInstall
  '';

  postFixup = ''
    (
      unset runtimeDependencies appendRunpaths
      autoPatchelf "$out/lib/arko-cli"
    )
    autoPatchelf "$out/lib/arko"
    makeQtWrapper "$out/lib/arko/arko-launch" "$out/bin/arko" \
      "''${gappsWrapperArgs[@]}" \
      --set-default ARKO_CLI_HOME "$out/lib/arko-cli" \
      --prefix PATH : "${
        lib.makeBinPath [
          coreutils
          gnugrep
          xdg-utils
        ]
      }"
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/lib/arko/arko" --version
    "$out/bin/arko" --json --version
    "$out/bin/arko-cli" --version
    desktop-file-validate "$out"/share/applications/*.desktop
    test "$(cat "$out/lib/arko/VERSION")" = "${finalAttrs.version}"
    test "$(env -i "$out/lib/arko/arko-update" kind)" = managed
    test "$(cat "$out/lib/arko/package-manager")" = nix
    if "$out/lib/arko/arko-update" install "$TMPDIR"; then exit 1; fi
    test -s "$out/lib/arko/Resources/Extensions/ublock/manifest.json"
    test -s "$out/share/icons/hicolor/256x256/apps/arko.png"
    runHook postInstallCheck
  '';

  meta = {
    description = "Chromium browser with a native sidebar, spaces and command line tools";
    homepage = "https://mistbreak.github.io/arko";
    license = lib.licenses.gpl3Only;
    mainProgram = "arko";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})

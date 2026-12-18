{
  lib,
  apple-sdk,
  stdenv,
  stdenvNoCC,

  copyDesktopItems,
  copyTree,
  darwin,
  desktopToDarwinBundle,
  makeDesktopItem,
  makeWrapper,
  runCommand,
  wrapGAppsHook3,
  writers,

  dsh-runtime,
  dsh-workspace,
  electron,
  gsettings-desktop-schemas,
  gtk3,
  libGL,
  nodejs-slim,
  patchelf,
  removeReferencesTo,
  python3,
  python3Packages,
  xcbuild,

  dshDesktopPnpm ? dsh-runtime.passthru.pnpm,
}:

let
  inherit (stdenvNoCC.hostPlatform) isDarwin isLinux;

  desktopId = "deepseek-ai-dsh-desktop";
  appDir = if isDarwin then "$out/Applications/DeepSeek Harness.app" else "$out/lib/dsh-desktop";
  appExecutable =
    if isDarwin then "${appDir}/Contents/MacOS/DeepSeek Harness" else "${appDir}/DeepSeek Harness";
  runtimeRoot = "${appDir}/${if isDarwin then "Contents/Resources" else "resources"}";
  storeReferencesToStrip = lib.optionals isDarwin [
    stdenv.cc
    apple-sdk
  ];
  storeReferenceArgs = lib.concatMapStringsSep " " (
    reference: "-t ${lib.escapeShellArg reference}"
  ) storeReferencesToStrip;
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "dsh-desktop";
  inherit (dsh-runtime) version;

  src = dsh-workspace.desktop;
  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  strictDeps = true;
  disallowedReferences = storeReferencesToStrip;

  nativeBuildInputs = [
    makeWrapper
    nodejs-slim
  ]
  ++ lib.optionals isDarwin [
    xcbuild # for plutil
    removeReferencesTo
    darwin.autoSignDarwinBinariesHook
    desktopToDarwinBundle
  ]
  ++ lib.optionals isLinux [
    copyDesktopItems
    wrapGAppsHook3
  ];

  buildInputs = lib.optionals isLinux [
    gsettings-desktop-schemas
    gtk3
  ];

  installPhase = ''
    runHook preInstall

    appDir="${appDir}"
    runtimeRoot="${runtimeRoot}"
  ''
  + lib.optionalString isDarwin ''
    mkdir -p "$out/Applications"
    ${copyTree.preserve {
      src = "${electron.dist}/Electron.app";
      dest = "$appDir";
      label = "dsh-desktop: Electron.app is missing";
    }}
    mv "$appDir/Contents/MacOS/Electron" "$appDir/Contents/MacOS/DeepSeek Harness"

    # The desktop source has no icon; use the upstream website logo.
    iconTheme=$(mktemp -d)
    install -Dm644 "${dsh-workspace.src}/website/public/favicon.svg" \
      "$iconTheme/icons/hicolor/scalable/apps/dsh.svg"
    convertIconTheme "$runtimeRoot" "$iconTheme" dsh
    rm "$runtimeRoot/electron.icns"

    plist="$appDir/Contents/Info.plist"
    plutil -replace CFBundleExecutable  -string "DeepSeek Harness"          "$plist"
    plutil -replace CFBundleIconFile    -string dsh.icns                    "$plist"
    plutil -replace CFBundleName        -string "DeepSeek Harness"          "$plist"
    plutil -replace CFBundleDisplayName -string "DeepSeek Harness"          "$plist"
    plutil -replace CFBundleIdentifier  -string ai.deepseek.harness.desktop "$plist"
  ''
  + lib.optionalString isLinux ''
    ${copyTree.preserve {
      src = electron.dist;
      dest = "$appDir";
      label = "dsh-desktop: Electron distribution is missing";
    }}
    mv "$appDir/electron" "$appDir/DeepSeek Harness"
    install -Dm644 "${dsh-workspace.src}/website/public/favicon.svg" \
      "$out/share/icons/hicolor/scalable/apps/${desktopId}.svg"
  ''
  + ''
    rm "$runtimeRoot/default_app.asar"

    # The renderer app tree comes from the desktop workspace, which links its
    # dependencies into the pnpm store.
    ${lib.concatMapStringsSep "\n"
      (
        entry:
        copyTree.followLinks {
          src = "$src/app/${entry}";
          dest = "$runtimeRoot/app/${entry}";
        }
      )
      [
        "lib"
        "renderer"
        "node_modules"
      ]
    }
    cp "$src/app/package.json" "$runtimeRoot/app/package.json"

    # The sealed installation is shared with the CLI instead of copied.
    ln -s ${dsh-runtime} "$runtimeRoot/app/dsh"

    mkdir -p "$runtimeRoot/runtime/bin"
    ln -s "${dshDesktopPnpm}/libexec/pnpm" "$runtimeRoot/runtime/pnpm"
    ln -s "${nodejs-slim}/bin/node" "$runtimeRoot/runtime/bin/node"

    primaryRuntime="$runtimeRoot/runtime/primary-runtime"
    mkdir -p "$primaryRuntime/dependencies/node/bin" "$primaryRuntime/dependencies/node/node_modules"
    ln -s "${nodejs-slim}/bin/node" "$primaryRuntime/dependencies/node/bin/node"
    printf '%s\n' 'Reserved for bundled Node packages.' > "$primaryRuntime/dependencies/node/node_modules/README.txt"
    ln -s "${dshDesktopPnpm}/libexec/pnpm" "$primaryRuntime/dependencies/pnpm"
    ln -s "${finalAttrs.passthru.pythonEnv}" "$primaryRuntime/dependencies/python"
    install -Dm644 ${
      writers.writeJSON "dsh-desktop-primary-runtime.json" {
        desktopVersion = finalAttrs.version;
        platform = if isDarwin then "darwin" else "linux";
        arch = stdenvNoCC.hostPlatform.node.arch;
        pythonPackages = {
          numpy = python3Packages.numpy.version;
          pandas = python3Packages.pandas.version;
          python-docx = python3Packages.python-docx.version;
          python-pptx = python3Packages.python-pptx.version;
          openpyxl = python3Packages.openpyxl.version;
          Pillow = python3Packages.pillow.version;
          lxml = python3Packages.lxml.version;
          XlsxWriter = python3Packages.xlsxwriter.version;
          python-dateutil = python3Packages.python-dateutil.version;
          six = python3Packages.six.version;
          tzdata = python3Packages.tzdata.version;
          typing_extensions = python3Packages.typing-extensions.version;
          et_xmlfile = python3Packages.et-xmlfile.version;
        };
        components = {
          python = python3.version;
          node = nodejs-slim.version;
          pnpm = dshDesktopPnpm.version;
          numpy = python3Packages.numpy.version;
          pandas = python3Packages.pandas.version;
        };
      }
    } "$primaryRuntime/runtime.json"
    install -Dm644 ${
      writers.writeJSON "dsh-desktop-runtime-versions.json" {
        schemaVersion = 1;
        node = nodejs-slim.version;
        pnpm = dshDesktopPnpm.version;
      }
    } "$runtimeRoot/runtime/versions.json"
    mkdir -p "$out/bin"
  ''
  + lib.optionalString isDarwin ''
    makeWrapper "${appExecutable}" "$out/bin/dsh-desktop" \
      --prefix PATH : "${runtimeRoot}/runtime/bin" \
      --prefix PATH : ${lib.makeBinPath finalAttrs.passthru.desktopRuntimeDeps} \
      --inherit-argv0
  ''
  + lib.optionalString isLinux ''
    ln -s "${appExecutable}" "$out/bin/dsh-desktop"
  ''
  + ''
    runHook postInstall
  '';

  preFixup =
    lib.optionalString isDarwin ''
      stripRuntimeReferences() {
        find "$out" -type f -exec ${lib.getExe removeReferencesTo} ${storeReferenceArgs} {} +
      }
      # Rewrite binaries before signing.
      postFixupHooks=(stripRuntimeReferences "''${postFixupHooks[@]}")
    ''
    + lib.optionalString isLinux ''
      gappsWrapperArgs+=(
        --prefix LD_LIBRARY_PATH : "${finalAttrs.passthru.sharpLibvips}/lib"
        --suffix LD_LIBRARY_PATH : ${
          lib.makeLibraryPath [
            libGL
            stdenv.cc.cc.lib
          ]
        }
       --set CHROME_DEVEL_SANDBOX "${appDir}/chrome-sandbox"
        --prefix PATH : "${runtimeRoot}/runtime/bin"
        --prefix PATH : ${lib.makeBinPath finalAttrs.passthru.desktopRuntimeDeps}
        --inherit-argv0
      )
    '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
  ''
  + lib.optionalString isLinux ''
    LD_LIBRARY_PATH="${
      lib.makeLibraryPath [
        finalAttrs.passthru.sharpLibvips
        libGL
        stdenv.cc.cc.lib
      ]
    }" node - <<'EOF'
    const sharp = require("${dsh-runtime}/node_modules/sharp");
    sharp({ create: { width: 8, height: 8, channels: 3, background: { r: 1, g: 2, b: 3 } } })
      .png()
      .toBuffer()
      .then((png) => console.log("dsh-desktop: sharp", sharp.versions.vips, png.length));
    EOF
  ''
  + ''
    runHook postInstallCheck
  '';

  desktopItems = lib.optional isLinux (makeDesktopItem {
    name = desktopId;
    desktopName = "DeepSeek Harness";
    exec = "dsh-desktop %U";
    terminal = false;
    icon = desktopId;
    startupWMClass = desktopId;
    categories = [ "Development" ];
  });

  passthru = {
    dshRuntime = dsh-runtime;

    desktopRuntimeDeps = [
      finalAttrs.passthru.pythonEnv
    ]
    ++ lib.remove dshDesktopPnpm dsh-runtime.passthru.runtimeDeps;
    sharpLibvips =
      runCommand "dsh-desktop-sharp-libvips-${dsh-runtime.version}"
        {
          nativeBuildInputs = [ patchelf ];
        }
        ''
          addon="$(find ${dsh-runtime} -name 'sharp-linux-*.node' | head -n 1)"
          if [ -z "$addon" ]; then
            echo "dsh-desktop: could not find sharp-linux-*.node under dsh-runtime" >&2
            exit 1
          fi

          soname="$(patchelf --print-needed "$addon" | grep -E '^libvips-cpp[.]so[.]' | head -n 1 || true)"
          if [ -z "$soname" ]; then
            echo "dsh-desktop: expected one libvips-cpp DT_NEEDED entry in $addon" >&2
            exit 1
          fi

          # sharp ships the libvips its addon links against; nixpkgs vips moves
          # on a different series, so borrowing it breaks the ABI match.
          libvips="$(find ${dsh-runtime} -path "*/@img/sharp-libvips-*/lib/$soname" -print -quit)"
          if [ -z "$libvips" ]; then
            echo "dsh-desktop: sharp addon requires $soname, but dsh-runtime ships no matching @img/sharp-libvips-* copy" >&2
            exit 1
          fi

          mkdir -p "$out/lib"
          ln -s "$libvips" "$out/lib/$soname"
          test -e "$out/lib/$soname"
        '';
    pythonEnv = python3.withPackages (
      ps: with ps; [
        numpy
        pandas
        python-docx
        python-pptx
        openpyxl
        pillow
        lxml
        xlsxwriter
        python-dateutil
        six
        tzdata
        typing-extensions
        et-xmlfile
      ]
    );
  };

  meta = {
    inherit (dsh-workspace.meta) homepage license;
    description = "DeepSeek Harness Electron desktop application";
    platforms = lib.platforms.linux ++ lib.platforms.darwin;
    mainProgram = "dsh-desktop";
  };
})

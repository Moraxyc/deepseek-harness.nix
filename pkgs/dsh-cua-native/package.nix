{
  lib,
  apple-sdk,
  dsh-workspace,
  fetchurl,
  python3,
  removeReferencesTo,
  rcodesign,
  replaceVars,
  stdenv,
  swiftPackages,
}:

let
  platformKey = with stdenv.hostPlatform.node; "${platform}-${arch}";
  # Pinned by @deepseek-ai/dsh-app-cast's devDependencies in the workspace.
  libreofficeKitVersion = "0.2.5";
  libreofficeKit = fetchurl {
    url = "https://registry.npmjs.org/@deepseek-ai/libreoffice-kit/-/libreoffice-kit-${libreofficeKitVersion}.tgz";
    hash = "sha256-urSzWqW6DAANYoywutziHCkulx5O+emtLQC6EztjPks=";
  };
  swiftTargetArch =
    if stdenv.hostPlatform.isAarch64 then
      "arm64"
    else if stdenv.hostPlatform.isx86_64 then
      "x86_64"
    else
      throw "dsh-cua-native: unsupported darwin arch ${stdenv.hostPlatform.cpu.arch}";
in
stdenv.mkDerivation (finalAttrs: {
  pname = "dsh-cua-native";
  inherit (dsh-workspace) src version;

  sourceRoot = "${finalAttrs.src.name}/packages/computer-use/cua-macos/native";
  strictDeps = true;
  disallowedReferences = [
    stdenv.cc
    apple-sdk
  ];
  dontConfigure = true;
  # Fixup rewrites Mach-O files and would invalidate the signature applied in installPhase.
  dontFixup = true;

  # The app-cast companion is compiled here instead of through its
  # build.mjs, which shells out to xcrun and codesign.
  prePatch = ''
    expectedKit=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["devDependencies"]["@deepseek-ai/libreoffice-kit"])' \
      "$src/packages/computer-use/app-cast/package.json")
    test "$expectedKit" = "${libreofficeKitVersion}" || {
      printf 'dsh-cua-native: libreoffice-kit pin %s != app-cast %s\n' "${libreofficeKitVersion}" "$expectedKit" >&2
      exit 1
    }
  '';

  patches = [
    (replaceVars ./nix-signing.patch {
      rcodesign = lib.getExe rcodesign;
    })
  ];

  nativeBuildInputs = [
    python3
    swiftPackages.swift
    swiftPackages.swiftpm
    swiftPackages.swiftpmHook
  ];
  swiftpmFlags = [
    "--build-system"
    "native"
    "--product"
    "dsh-cua-native"
  ];

  preBuild = ''
    export HOME="$TMPDIR/home"
    export CLANG_MODULE_CACHE_PATH="$TMPDIR/clang-module-cache"
    export SWIFTPM_MODULECACHE_OVERRIDE="$TMPDIR/swiftpm-module-cache"
    mkdir -p "$HOME" "$CLANG_MODULE_CACHE_PATH" "$SWIFTPM_MODULECACHE_OVERRIDE"
  '';

  postBuild = ''
    export COMPANION_DIR="$TMPDIR/app-cast-companion"
    mkdir -p "$COMPANION_DIR"
    cp ${libreofficeKit} "$TMPDIR/libreoffice-kit.tgz"
    tar -xzf "$TMPDIR/libreoffice-kit.tgz" -C "$TMPDIR"
    sdk="$TMPDIR/package/frame-forwarding"
    cp "$sdk/LICENSE" "$COMPANION_DIR/dsh-app-cast-helper.LICENSE"
    swiftc -swift-version 5 -O \
      -target ${swiftTargetArch}-apple-macosx14.0 \
      -I "$sdk/include" \
      -import-objc-header "$src/packages/computer-use/app-cast/native/macos/Bridge.h" \
      "$src/packages/computer-use/app-cast/native/macos/"*.swift \
      "$sdk/prebuilds/${platformKey}/libdsh_frame_forwarding_sdk.a" \
      -lc++ -lbsm \
      -framework ScreenCaptureKit -framework Metal -framework IOSurface \
      -framework CoreFoundation -framework CoreMedia -framework CoreVideo \
      -framework AppKit -framework CoreGraphics -framework ApplicationServices \
      -o "$COMPANION_DIR/dsh-app-cast-helper"
    ${lib.getExe removeReferencesTo} -t ${stdenv.cc} -t ${apple-sdk} \
      "$(swiftpmBinPath)/dsh-cua-native" \
      "$COMPANION_DIR/dsh-app-cast-helper"
  '';

  installPhase = ''
    runHook preInstall

    python3 - "$(swiftpmBinPath)/dsh-cua-native" \
      "$out/lib/dsh-cua-native/native/bin/${platformKey}" \
      "$TMPDIR/app-cast-companion/dsh-app-cast-helper" <<'PY'
    import sys
    from pathlib import Path
    from build_app import publish

    publish(Path(sys.argv[1]), Path(sys.argv[2]), "-", Path("Info.plist"),
            Path(sys.argv[3]))
    PY

    runHook postInstall
  '';

  meta = {
    description = "Source-built macOS Computer Use helper for DeepSeek Harness";
    descriptions.zh-CN = "从源码构建的 macOS Computer Use 原生辅助程序";
    descriptions.ja = "ソースからビルドする macOS Computer Use ヘルパー";
    homepage = "https://github.com/deepseek-ai/deepseek-harness";
    license = lib.licenses.mit;
    platforms = lib.platforms.darwin;
  };
})

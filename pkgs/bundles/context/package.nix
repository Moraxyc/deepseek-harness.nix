{
  lib,
  bun,
  dshSources,
  fetchPnpmDeps,
  buildDshBundle,
  copyTree,
  dsh-runtime,
  pnpmConfigHook,
  pnpm_11,
}:
buildDshBundle (finalAttrs: {
  pname = "dsh-context";
  inherit (dshSources."bundles.context") version src;

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_11;
    fetcherVersion = 4;
    hash = dshSources."bundles.context".pnpmDepsHash;
  };

  npmDeps = null;
  npmConfigHook = pnpmConfigHook;
  pnpmInstallFlags = [ "--no-runtime" ];
  npmBuildScript = "build";
  nativeBuildInputs = [
    bun
    pnpm_11
  ];
  disallowedReferences = [
    bun
    pnpm_11
  ];
  # 0.101.0 requires dsh >=0.3.0-rc.5, while the pinned runtime is 0.3.0-rc.4.
  overrideDshEngineVersion = true;
  installation = dsh-runtime;

  installPhase = ''
    runHook preInstall

    appDir="$out/lib/node_modules/dsh-context"
    mkdir -p "$appDir/node_modules"
    archive=$(npm pack --ignore-scripts --loglevel error \
      --cache "$TMPDIR/npm-cache" --pack-destination "$TMPDIR")
    tar -xzf "$TMPDIR/$archive" --strip-components=1 -C "$appDir"
    ${copyTree.followLinks {
      src = "node_modules/zod";
      dest = "$appDir/node_modules/zod";
    }}

    runHook postInstall
  '';

  passthru.requiresWeb = true;

  meta = {
    description = "Context insight and management plugin for DeepSeek Harness";
    descriptions.zh-CN = "DeepSeek Harness 上下文洞察与管理插件";
    descriptions.ja = "DeepSeek Harness のコンテキストを把握・管理するプラグイン";
    homepage = "https://github.com/bowenliang123/dsh-context";
    license = lib.licenses.asl20;
    platforms = bun.meta.platforms;
  };
})

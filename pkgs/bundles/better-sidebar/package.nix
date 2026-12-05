{
  lib,
  dshSources,
  buildDshBundle,
  dsh-runtime,
  pnpmConfigHook,
}:
buildDshBundle.fromPnpmWorkspace (finalAttrs: {
  pname = "dsh-better-sidebar";
  inherit (dshSources."bundles.better-sidebar") version src;
  deployPackage = "dsh-better-sidebar";
  stripPrepareScripts = true;
  installation = dsh-runtime;

  pnpmDepsHash = dshSources."bundles.better-sidebar".pnpmDepsHash;

  npmDeps = null;
  npmConfigHook = pnpmConfigHook;
  npmBuildScript = "build";

  # dsh 0.2.3-alpha.4 removed @deepseek-ai/dsh-session/surface: isSurfaceEligibleType
  # moved to the package root and foldSurface moved to @deepseek-ai/dsh-session-store.
  postBuild = ''
    substituteInPlace lib/index.js \
      --replace-fail \
      'import { foldSurface, isSurfaceEligibleType } from "@deepseek-ai/dsh-session/surface";' \
      $'import { isSurfaceEligibleType } from "@deepseek-ai/dsh-session";\nimport { foldSurface } from "@deepseek-ai/dsh-session-store";'
  '';

  preDeploy = ''
    jq 'del(.scripts.prepare)' package.json > package.json.tmp
    mv package.json.tmp package.json
  '';

  postNormalizeDeploy = ''
    find "$out/lib/node_modules" -type f -path '*/build/*' ! -name '*.node' -delete
    find "$out/lib/node_modules" -depth -type d -empty -delete
  '';

  passthru.requiresWeb = true;

  meta = {
    description = "VSCode-like right sidebar for the DSH web UI";
    descriptions.zh-CN = "为 DSH Web 界面提供 VSCode 风格右侧侧边栏";
    descriptions.ja = "DSH Web UI に VS Code 風の右サイドバーを提供";
    homepage = "https://github.com/omdsh-dev/DSH-better-sidebar";
    license = lib.licenses.mit;
    platforms = lib.platforms.unix;
  };
})

{
  lib,
  buildNpmPackage,
  fetchFromGitea,
}:
buildNpmPackage (finalAttrs: {
  pname = "inbuxa-admin";
  version = "27.1-rc.24";

  src = fetchFromGitea {
    domain = "git.coffeylabs.org";
    owner = "inbuxa";
    repo = "inbuxa-admin";
    rev = "v${finalAttrs.version}";
    hash = "sha256-+XsB46eGSVwdnJ6lHFfGTld36HxaeeXdtA9TKpXyIk0=";
  };

  patches = [./admin-nix-fixes.patch];

  npmDepsHash = "sha256-sogipXHgUXJMWGXR0O6PvWshwvDxAnxWDt6zQXcOi/8=";

  doCheck = true;

  checkPhase = ''
    runHook preCheck
    npm run test
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/inbuxa-admin
    cp -r dist/. $out/share/inbuxa-admin/

    runHook postInstall
  '';

  dontCheckForBrokenSymlinks = true;

  meta = {
    description = "Administration console for the inbuxa mail server";
    homepage = "https://git.coffeylabs.org/inbuxa/inbuxa-admin";
    license = lib.licenses.agpl3Only;
    platforms = lib.platforms.unix;
  };
})

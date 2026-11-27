{
  lib,
  stdenv,
  buildNpmPackage,
  fetchFromGitea,
  fetchNpmDeps,
  makeWrapper,
  nodejs,
}:
buildNpmPackage (finalAttrs: {
  pname = "inbuxa-webmail";
  version = "27.1-rc.16";

  src = fetchFromGitea {
    domain = "git.coffeylabs.org";
    owner = "inbuxa";
    repo = "inbuxa-webmail";
    rev = "inbuxa-v${finalAttrs.version}";
    hash = "sha256-CcBwwB2vVjnYb2O8+GxtlvuU72od58AfHUQBpScmVPQ=";
  };

  patches = [./webmail-nix-fixes.patch];

  preCheck = ''
    rm -f server/src/version.test.ts server/src/imageproxy.test.ts
  '';

  npmDeps = fetchNpmDeps {
    inherit (finalAttrs) pname version src;
    hash = "sha256-zMpdfKkoJyfkdX0UddPuvKoCtkFM1CMc5x5bDG9I0XM=";
    postPatch = ''
      patch -p1 < ${./webmail-nix-fixes.patch}
    '';
  };

  nativeBuildInputs = [makeWrapper];

  __darwinAllowLocalNetworking = true;

  doCheck = true;

  checkPhase = ''
    runHook preCheck
    npm run test
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall

    root=$out/lib/inbuxa-webmail
    mkdir -p $root/server $root/web $root/node_modules/@hono $out/bin

    cp -r server/dist $root/server/dist
    cp -r web/dist $root/web/dist
    cp -r scripts $root/scripts
    cp VERSION $root/VERSION
    cp -r node_modules/hono $root/node_modules/hono
    cp -r node_modules/@hono/node-server $root/node_modules/@hono/node-server

    makeWrapper ${nodejs}/bin/node $out/bin/inbuxa-webmail \
      --add-flags "$root/server/dist/index.js"

    runHook postInstall
  '';

  meta = {
    description = "JMAP webmail: mail, calendars, contacts, files and filters for the inbuxa mail server";
    homepage = "https://git.coffeylabs.org/inbuxa/inbuxa-webmail";
    license = lib.licenses.agpl3Only;
    mainProgram = "inbuxa-webmail";
    platforms = lib.platforms.unix;
  };
})

{
  lib,
  rustPlatform,
  fetchFromGitea,
  aws-lc,
  pkg-config,
}:
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "inbuxa-cli";
  version = "27.1-rc.3";

  src = fetchFromGitea {
    domain = "git.coffeylabs.org";
    owner = "inbuxa";
    repo = "inbuxa-cli";
    rev = "v${finalAttrs.version}";
    hash = "sha256-QgXH+RH0hjxtY4NQkL0+1QYf4W2GmgBgtKQGqFIjUoM=";
  };

  cargoLock.lockFile = "${finalAttrs.src}/Cargo.lock";

  # aws-lc-sys (via rustls' aws-lc-rs provider) links the system aws-lc
  # (nixpkgs' cargo hooks set AWS_LC_SYS_USE_SYSTEM=1) — same as the server.
  nativeBuildInputs = [
    pkg-config
    rustPlatform.bindgenHook
  ];

  buildInputs = [aws-lc];

  doCheck = true;

  doInstallCheck = true;

  installCheckPhase = ''
    runHook preInstallCheck
    version=$($out/bin/inbuxa-cli --version)
    echo "inbuxa-cli reports: $version"
    echo "$version" | grep -q "27.1"
    runHook postInstallCheck
  '';

  meta = {
    description = "Command-line administration for the inbuxa mail server";
    homepage = "https://git.coffeylabs.org/inbuxa/inbuxa-cli";
    license = lib.licenses.agpl3Only;
    mainProgram = "inbuxa-cli";
    platforms = lib.platforms.unix;
  };
})

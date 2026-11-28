{
  lib,
  stdenv,
  rustPlatform,
  fetchFromGitea,
  pkg-config,
  cacert,
  aws-lc,
  zlib,
  sqlite,
  zstd,
  openssl,
  bzip2,
  rust-jemalloc-sys,
  rdkafka,
  foundationdb,
  buildFeatures ?
    [
      "sqlite"
      "postgres"
      "mysql"
      "rocks"
      "s3"
      "redis"
      "azure"
      "nats"
      "zenoh"
      "kafka"
    ]
    ++ lib.optionals stdenv.hostPlatform.isLinux ["foundationdb"],
}:
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "inbuxa-server";
  version = "27.1-rc.49";

  inherit buildFeatures;

  patches = [./inbuxa-server-nix-fixes.patch];

  src = fetchFromGitea {
    domain = "git.coffeylabs.org";
    owner = "inbuxa";
    repo = "inbuxa-server";
    rev = "v${finalAttrs.version}";
    hash = "sha256-n/ZB5Hh1IGBcU4oIP8fUAZ1FAmPDCWAPlnjvpELA28c=";
  };

  cargoLock.lockFile = "${finalAttrs.src}/Cargo.lock";

  cargoBuildFlags = [
    "-p"
    "inbuxa"
  ];
  cargoTestFlags = finalAttrs.cargoBuildFlags;

  nativeBuildInputs = [
    pkg-config
    rustPlatform.bindgenHook
    cacert
  ];
  buildInputs =
    [
      aws-lc
      zlib
      sqlite
      zstd
      openssl
      bzip2
      rust-jemalloc-sys
      rdkafka
    ]
    ++ lib.optionals stdenv.hostPlatform.isLinux [foundationdb];

  env = lib.optionalAttrs stdenv.hostPlatform.isLinux {
    FDB_CLIENT_LIB_PATH = "${lib.getLib foundationdb}/lib";
  };

  doCheck = true;

  doInstallCheck = true;

  installCheckPhase = ''
    runHook preInstallCheck
    version=$($out/bin/inbuxa --version)
    echo "inbuxa reports: $version"
    echo "$version" | grep -q "27.1"
    runHook postInstallCheck
  '';

  meta = {
    description = "Mail and collaboration server: JMAP, IMAP, POP3, SMTP, CalDAV, CardDAV and WebDAV in one Rust binary";
    homepage = "https://inbuxa.org";
    license = lib.licenses.agpl3Only;
    mainProgram = "inbuxa";
    platforms = lib.platforms.unix;
  };
})

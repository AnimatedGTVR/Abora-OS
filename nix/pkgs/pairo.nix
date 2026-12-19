{ rustPlatform }:
rustPlatform.buildRustPackage {
  pname = "pairo";
  version = "0.1.0";
  src = ../../testing/pairo;
  cargoLock.lockFile = ../../testing/pairo/Cargo.lock;
}

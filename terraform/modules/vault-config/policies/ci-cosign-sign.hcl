# Sign only - the key can't be read or exported.
path "transit/sign/cosign-dbp" {
  capabilities = ["update"]
}
path "transit/sign/cosign-dbp/*" {
  capabilities = ["update"]
}
path "transit/keys/cosign-dbp" {
  capabilities = ["read"]
}

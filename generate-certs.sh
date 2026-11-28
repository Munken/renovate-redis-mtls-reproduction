#!/bin/sh
set -eu
umask 077

# Run using the Compose certgen service, after stopping Redis.
directory=$(mktemp -d)
trap 'rm -rf "$directory"' EXIT HUP INT TERM

openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 1 \
  -subj '/CN=Renovate Redis mTLS Test CA' \
  -addext 'basicConstraints=critical,CA:TRUE' \
  -addext 'keyUsage=critical,keyCertSign,cRLSign' \
  -keyout "$directory/ca.key" -out "$directory/ca.crt"

openssl req -new -newkey rsa:2048 -nodes \
  -subj '/CN=redis' \
  -keyout "$directory/server.key" -out "$directory/server.csr"
cat > "$directory/server.ext" <<'EOF'
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=DNS:redis
EOF
openssl x509 -req -sha256 -days 1 \
  -in "$directory/server.csr" -CA "$directory/ca.crt" \
  -CAkey "$directory/ca.key" -set_serial 2 \
  -extfile "$directory/server.ext" -out "$directory/server.crt"

openssl req -new -newkey rsa:2048 -nodes \
  -subj '/CN=renovate' \
  -keyout "$directory/client.key" -out "$directory/client.csr"
cat > "$directory/client.ext" <<'EOF'
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=clientAuth
EOF
openssl x509 -req -sha256 -days 1 \
  -in "$directory/client.csr" -CA "$directory/ca.crt" \
  -CAkey "$directory/ca.key" -set_serial 3 \
  -extfile "$directory/client.ext" -out "$directory/client.crt"

openssl verify -CAfile "$directory/ca.crt" -purpose sslserver "$directory/server.crt"
openssl verify -CAfile "$directory/ca.crt" -purpose sslclient "$directory/client.crt"

mkdir -p /certs/server /certs/client
cp "$directory/ca.crt" "$directory/server.crt" "$directory/server.key" /certs/server/
cp "$directory/ca.crt" "$directory/client.crt" "$directory/client.key" /certs/client/
chown -R 12021:12021 /certs/server /certs/client
chmod 700 /certs/server /certs/client
chmod 600 /certs/server/* /certs/client/*

echo 'Generated one-day test certificates in the Compose TLS volumes.'
# The temporary CA private key is deleted by the trap; it is not mounted into services.

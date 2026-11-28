# Renovate Redis mTLS reproduction

Minimal Docker Compose reproduction for [renovatebot/renovate#48482](https://github.com/renovatebot/renovate/pull/48482).
It runs the actual Renovate CLI against Redis configured to require client certificates, rather than mocking the Redis client.

## Current behavior

Released versions without the PR's changes cannot supply Redis client certificate, private key, or CA file paths.
This reproduction pins Renovate to PR commit `cb9f24f047cd3a1eaea291bb97a03d8105ee4366`, which includes the mTLS implementation.
It builds and runs Renovate from that source commit; it does not depend on a PR container image being published.

## Expected behavior

- Redis has no plaintext listener (`port 0`) and requires client certificates (`tls-auth-clients yes`).
- A TLS client without a certificate is rejected.
- Renovate connects with `redisCertificate`, `redisPrivateKey`, and `redisCertificateAuthority` file paths.
- A dependency lookup writes Redis cache entries; a second Renovate process reads cached results.
- Server certificate and hostname verification remain enabled.

## Requirements

- Docker with Docker Compose v2 or newer.
- Internet access to GitHub/GHCR during the build, Docker Hub for Redis, and the public npm registry for dependency lookup.
- Enough disk space for a Renovate source build and its development dependencies.

No host Node.js, pnpm, OpenSSL, or GitHub token is needed to run the reproduction.
Renovate uses the local platform in lookup-only mode with a single npm dependency, `is-number@6.0.0`.
It cannot create dependency pull requests or modify a remote repository.

## Run the verification

```sh
git clone https://github.com/Munken/renovate-redis-mtls-reproduction.git
cd renovate-redis-mtls-reproduction
./verify.sh
```

The first build takes longer because it installs Renovate from the pinned source commit.
The script stops any existing containers belonging to this Compose project, generates fresh certificates, starts Redis, and runs Renovate twice.
Each Renovate invocation is limited to five minutes so connection failures do not retry indefinitely.
The script stops the project's containers on exit.

Success ends with:

```text
PASS: Redis rejected an uncertified client; Renovate wrote and read its cache over mTLS.
```

Evidence is retained in the gitignored `logs/` directory:

- `no-client-certificate.log` and `redis.log`: rejected uncertified connection.
- `renovate-first.log`: real Renovate invocation and successful Redis initialization.
- `cache-keys.log` and `first-commandstats.log`: cache keys and Redis `SET`/`GET` commands.
- `renovate-second.log` and `second-commandstats.log`: cache-hit log and Redis reads from a fresh Renovate process.

Renovate trace logs use JSON format; credentials loaded from files are sanitized by Renovate's logger.
This script flushes only the dedicated, unexposed Redis instance belonging to this reproduction.
Redis is not exposed on any host port.

## Run manually

```sh
docker compose build renovate
docker compose down
docker compose run --rm certgen
docker compose up -d --wait redis
docker compose run --rm renovate
docker compose run --rm renovate
```

Inspect cache keys:

```sh
docker compose run --rm --no-deps redis-cli \
  --tls --cacert /tls/ca.crt --cert /tls/client.crt --key /tls/client.key \
  -h redis -p 6379 --scan --pattern 'mtls-repro:*'
```

## Certificates and security

`generate-certs.sh` runs inside the Compose `certgen` service, so it does not require host OpenSSL.
It generates a test CA, a server certificate with `DNS:redis` and `serverAuth`, and a client certificate with `clientAuth`.
Certificates are valid for one day and are intended only for this isolated reproduction.

Leaf private keys are stored in named Docker volumes, readable only by UID/GID `12021`, and mounted read-only into the services.
Redis and Renovate run as that non-root UID/GID.
Redis also mounts the client material so its healthcheck can authenticate.
The CA private key is deleted after signing and is never mounted into Redis or Renovate.
No generated keys or certificates are committed to Git.

Stop Redis before generating replacement certificates because a new CA is generated each time.
The PR implementation loads files only at Redis cache initialization; this reproduction does not demonstrate automatic certificate rotation or Redis Cluster.

## Cleanup

```sh
docker compose down --volumes
```

This removes this Compose project's containers, network, and generated TLS volumes.
The locally built image and gitignored logs remain available.

## Test another Renovate revision

```sh
RENOVATE_REF=<commit-or-branch> ./verify.sh
```

The ref is fetched from `Munken/renovate`. The default remains pinned to the PR commit.
Prefer a full commit SHA, because Docker may reuse a cached build for an unchanged branch name.

#!/bin/sh
set -eu

cd "$(dirname "$0")"
mkdir -p logs

redis_cli() {
  docker compose run --rm --no-deps redis-cli \
    --tls --cacert /tls/ca.crt --cert /tls/client.crt --key /tls/client.key \
    -h redis -p 6379 "$@"
}

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

cleanup() {
  docker compose logs --no-color redis > logs/redis.log 2>&1 || true
  docker compose down
}

echo 'Building Renovate from the pinned PR commit...'
docker compose build renovate

# Stop this reproduction's Redis before replacing its certificates.
docker compose down
trap cleanup EXIT HUP INT TERM
docker compose run --rm certgen > logs/certgen.log 2>&1
docker compose up -d --wait --wait-timeout 60 redis

echo 'Checking Redis requires client certificates...'
if docker compose run --rm --no-deps redis-cli \
  --tls --cacert /tls/ca.crt -h redis -p 6379 ping \
  > logs/no-client-certificate.log 2>&1; then
  fail 'Redis accepted a connection without a client certificate.'
fi
docker compose logs --no-color redis > logs/redis.log
grep -q 'peer did not return a certificate' logs/redis.log || \
  fail 'Redis did not report rejecting the missing client certificate; see logs/redis.log.'

echo 'Running Renovate to populate the Redis cache over mTLS...'
redis_cli FLUSHDB > /dev/null
redis_cli CONFIG RESETSTAT > /dev/null
if ! docker compose run --rm renovate > logs/renovate-first.log 2>&1; then
  cat logs/renovate-first.log >&2
  fail 'The first Renovate run failed.'
fi
grep -q 'Redis cache connected' logs/renovate-first.log || \
  fail 'Renovate did not connect to Redis.'

redis_cli --scan --pattern 'mtls-repro:*' > logs/cache-keys.log
grep -Fq 'mtls-repro:datasource-npm:cache-provider-https://registry.npmjs.org/is-number' \
  logs/cache-keys.log || fail 'Renovate did not cache the is-number dependency lookup.'
redis_cli INFO commandstats | tr -d '\r' > logs/first-commandstats.log
grep -Eq '^cmdstat_set:calls=[1-9][0-9]*,' logs/first-commandstats.log || \
  fail 'Redis did not observe SET commands.'
grep -Eq '^cmdstat_get:calls=[1-9][0-9]*,' logs/first-commandstats.log || \
  fail 'Redis did not observe GET commands.'

echo 'Running Renovate again to exercise a Redis cache hit...'
redis_cli CONFIG RESETSTAT > /dev/null
if ! docker compose run --rm renovate > logs/renovate-second.log 2>&1; then
  cat logs/renovate-second.log >&2
  fail 'The second Renovate run failed.'
fi
grep -q 'Returning cached value' logs/renovate-second.log || \
  fail 'Renovate did not report a cache hit.'
redis_cli INFO commandstats | tr -d '\r' > logs/second-commandstats.log
grep -Eq '^cmdstat_get:calls=[1-9][0-9]*,' logs/second-commandstats.log || \
  fail 'The second Renovate run did not read from Redis.'

echo 'PASS: Redis rejected an uncertified client; Renovate wrote and read its cache over mTLS.'
echo 'Evidence is in logs/. Containers are stopped on exit; TLS volumes are retained.'

#!/usr/bin/env bash
# Functional e2e tests for mwaeckerlin/redis.
# Usage: bash tests/run.sh
set -euo pipefail

cd "$(dirname "$0")/.."
COMPOSE="tests/docker-compose.yml"
# the content of the secret redis_password, with the line break a secret file
# usually ends in
export E2E_REDIS_PASSWORD=$'e2e-file-password-12\n'
export E2E_REDIS_EMPTY_PASSWORD=$'\n'

source tests/stack.sh
stack_use redis-e2e "$COMPOSE"
stack_down || exit 1
trap stack_exit EXIT

PASS=0
FAIL=0
_pass() { PASS=$((PASS + 1)); echo "  PASS  $1"; }
_fail() { FAIL=$((FAIL + 1)); echo "  FAIL  $1: $2"; }

_cli() { docker compose -f "$COMPOSE" exec -T cli redis-cli "$@"; }

_wait_ping() {
    local host="$1" tries=30
    while (( tries-- > 0 )); do
        if [[ "$(_cli -h "$host" ping 2>/dev/null || true)" == "PONG" ]]; then
            return 0
        fi
        sleep 1
    done
    return 1
}

echo "==> Building the image under test..."
docker compose -f "$COMPOSE" build redis

echo "==> Starting test stack..."
docker compose -f "$COMPOSE" up -d --wait redis redis-auth cli
docker compose -f "$COMPOSE" up -d redis-plain redis-secret

# 1. liveness
if [[ "$(_cli -h redis ping)" == "PONG" ]]; then
    _pass "ping"
else
    _fail "ping" "no PONG from redis"
fi

# 2. basic data operations
_cli -h redis set e2e-key e2e-value > /dev/null
if [[ "$(_cli -h redis get e2e-key)" == "e2e-value" ]]; then
    _pass "set_get"
else
    _fail "set_get" "stored value not returned"
fi

# 3. persistence across a restart (AOF is on by default; /data volume)
docker compose -f "$COMPOSE" restart redis > /dev/null 2>&1
if _wait_ping redis && [[ "$(_cli -h redis get e2e-key)" == "e2e-value" ]]; then
    _pass "aof_persistence_across_restart"
else
    _fail "aof_persistence_across_restart" "value lost after container restart"
fi

# 4. REDIS_PASSWORD is enforced: unauthenticated commands fail...
if _cli -h redis-auth get e2e-key 2>&1 | grep -q "NOAUTH"; then
    _pass "auth_required_without_password"
else
    _fail "auth_required_without_password" "server accepted a command without AUTH"
fi

# ...and the configured password works.
if [[ "$(_cli -h redis-auth -a e2e-test-password-12 --no-auth-warning ping)" == "PONG" ]]; then
    _pass "auth_with_password"
else
    _fail "auth_with_password" "PING with correct password failed"
fi

# 4b. REDIS_PASSWORD_FILE: the password comes from the secret file, without
# its final line break
_wait_ping_auth() {
    local host="$1" password="$2" tries=30
    while (( tries-- > 0 )); do
        if [[ "$(_cli -h "$host" -a "$password" --no-auth-warning ping 2>/dev/null || true)" == "PONG" ]]; then
            return 0
        fi
        sleep 1
    done
    return 1
}
if _wait_ping_auth redis-secret e2e-file-password-12; then
    _pass "auth_with_password_file"
else
    _fail "auth_with_password_file" "PING with the password of the secret file failed: $(docker compose -f "$COMPOSE" logs --no-color --tail 5 redis-secret 2>&1)"
fi
if _cli -h redis-secret get e2e-key 2>&1 | grep -q "NOAUTH"; then
    _pass "password_file_required_without_password"
else
    _fail "password_file_required_without_password" "server with REDIS_PASSWORD_FILE accepted a command without AUTH"
fi

# ...and a secret with nothing but a line break stops the container
EMPTY_OUT="$(docker compose -f "$COMPOSE" --profile empty-secret run --rm --no-deps redis-secret-empty --healthcheck 2>&1 || true)"
if [[ "$EMPTY_OUT" == *"invalid REDIS_PASSWORD_FILE: /run/secrets/redis_password_empty is empty"* ]]; then
    _pass "reject_empty_password_file"
else
    _fail "reject_empty_password_file" "expected «is empty»: ${EMPTY_OUT}"
fi

# 5. eviction policy from env default reaches the server config
if _cli -h redis config get maxmemory-policy | grep -q "allkeys-lfu"; then
    _pass "maxmemory_policy_default"
else
    _fail "maxmemory_policy_default" "expected allkeys-lfu from image default"
fi

# 6. the image checks its own health: Docker reports it healthy from the
# HEALTHCHECK of the image, without one in the compose file
_health() { docker inspect --format '{{.State.Health.Status}}' "$(docker compose -f "$COMPOSE" ps -q "$1")" 2>/dev/null || true; }
STATE=""
for _ in $(seq 1 30); do
    STATE="$(_health redis-plain)"
    [[ "$STATE" == "healthy" ]] && break
    sleep 1
done
if [[ "$STATE" == "healthy" ]]; then
    _pass "image_healthcheck_healthy"
else
    _fail "image_healthcheck_healthy" "health state «${STATE}», expected healthy from the image's own HEALTHCHECK"
fi

# ...and the check is a PING answered with PONG, not a bare TCP connect: with a
# wrong password the server still accepts the connection and refuses the PING
if docker compose -f "$COMPOSE" exec -T -e REDIS_PASSWORD=wrong-password-12 redis-auth /usr/bin/init --healthcheck; then
    _fail "healthcheck_refuses_wrong_password" "the check passed with a wrong password"
else
    _pass "healthcheck_refuses_wrong_password"
fi
if docker compose -f "$COMPOSE" exec -T redis-auth /usr/bin/init --healthcheck; then
    _pass "healthcheck_with_password"
else
    _fail "healthcheck_with_password" "the check failed with the container's own password"
fi
STATE=""
for _ in $(seq 1 60); do
    STATE="$(_health redis-secret)"
    [[ "$STATE" == "healthy" ]] && break
    sleep 1
done
if [[ "$STATE" == "healthy" ]]; then
    _pass "healthcheck_with_password_file"
else
    _fail "healthcheck_with_password_file" "health state «${STATE}», expected healthy with the password of REDIS_PASSWORD_FILE"
fi
if docker compose -f "$COMPOSE" exec -T -e REDIS_PORT=6390 redis /usr/bin/init --healthcheck; then
    _fail "healthcheck_refuses_closed_port" "the check passed against a port nobody serves"
else
    _pass "healthcheck_refuses_closed_port"
fi

# 7. the user the server runs as: deployments give /data to this uid
PASSWD="$(docker compose -f "$COMPOSE" cp redis:/etc/passwd - | tar -xO)"
REDIS_UID="$(awk -F: '$1 == "redis" { print $3 }' <<< "$PASSWD")"
if [[ "$REDIS_UID" == "102" ]]; then
    _pass "redis_user_uid_102"
else
    _fail "redis_user_uid_102" "the user redis has uid «${REDIS_UID}»"
fi

# 8. a snapshot that the current official redis:latest writes is loaded: the
# image under test creates the volume (owned by uid 102), the official image
# writes dump.rdb into it as the same uid, the image under test loads it
# (regression: Redis 8.8.0 refused «RDB format version 15» from redis:latest)
docker compose -f "$COMPOSE" up -d --wait redis-rdb > /dev/null
docker compose -f "$COMPOSE" stop redis-rdb > /dev/null 2>&1
docker compose -f "$COMPOSE" up -d rdb-writer > /dev/null
_wait_ping rdb-writer || true
WRITER_VERSION="$(_cli -h rdb-writer info server | tr -d '\r' | awk -F: '$1 == "redis_version" { print $2 }')"
_cli -h rdb-writer set rdb-key rdb-value > /dev/null
_cli -h rdb-writer save > /dev/null
docker compose -f "$COMPOSE" stop rdb-writer > /dev/null 2>&1
docker compose -f "$COMPOSE" start redis-rdb > /dev/null 2>&1
if _wait_ping redis-rdb && [[ "$(_cli -h redis-rdb get rdb-key)" == "rdb-value" ]]; then
    _pass "loads_snapshot_of_redis_latest"
else
    _fail "loads_snapshot_of_redis_latest" "snapshot of redis:latest ${WRITER_VERSION} not loaded: $(docker compose -f "$COMPOSE" logs --no-color --tail 5 redis-rdb 2>&1)"
fi

# 9. the server is the release of the official redis:alpine
SERVER_VERSION="$(_cli -h redis info server | tr -d '\r' | awk -F: '$1 == "redis_version" { print $2 }')"
OFFICIAL_VERSION="$(docker compose -f "$COMPOSE" exec -T cli redis-server --version | sed -n 's/.* v=\([^ ]*\) .*/\1/p')"
if [[ -n "$SERVER_VERSION" && "$SERVER_VERSION" == "$OFFICIAL_VERSION" ]]; then
    _pass "server_is_release_of_redis_alpine"
else
    _fail "server_is_release_of_redis_alpine" "server ${SERVER_VERSION}, redis:alpine ${OFFICIAL_VERSION}"
fi

echo ""
echo "==> Functional results: ${PASS} passed, ${FAIL} failed"
[[ ${FAIL} -eq 0 ]] || exit 1

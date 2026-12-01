# Redis

**Run Redis with persistence, authentication and a shell-free runtime.**

`mwaeckerlin/redis` packages `redis-server`, its shared libraries and a compiled configuration program on `mwaeckerlin/scratch`. It contains no shell, perl, busybox, `redis-cli` or package manager. Applications connect over RESP on port 6379.

In `mwaeckerlin/mailservice`, Redis stores Rspamd's Bayes training, greylist state, rate-limit counters and fuzzy caches. The image also runs independently for other Redis clients.

## Operators

### Configuration

| Variable | Default | Effect |
| --- | --- | --- |
| `REDIS_BIND` | `0.0.0.0` | Listen on every IPv4 interface inside the container. The Docker network determines which peer containers can connect. |
| `REDIS_PORT` | `6379` | TCP port inside the container. |
| `REDIS_PASSWORD` | empty | Enable `requirepass`; clients must authenticate with `AUTH`. Set a password on shared or less trusted networks. |
| `REDIS_PASSWORD_FILE` | empty | Read the password from a regular file, such as a Docker secret at `/run/secrets/redis_password`. The file must be readable by uid 102. A trailing line break is removed. Set either this variable or `REDIS_PASSWORD`. |
| `REDIS_APPENDONLY` | `yes` | Write the append-only log below `/data` to retain updates across restarts. |
| `REDIS_SAVE` | `3600 1 300 100 60 10000` | RDB snapshot schedule, alongside the append-only log. |
| `REDIS_MAXMEMORY` | empty | Leave the dataset without a configured eviction threshold. Set a value such as `256mb` to apply the eviction policy above that threshold. This setting does not impose a hard process or container RAM limit. |
| `REDIS_MAXMEMORY_POLICY` | `allkeys-lfu` | Evict the least frequently used keys once a memory limit is reached. The policy is always configured and also applies after a runtime `CONFIG SET maxmemory`. |

The default sets no dataset memory limit. A configured threshold permits eviction of stored state under the default policy, which can remove Bayes training, greylist entries or rate-limit counters. AOF and replication buffers are excluded from the memory counted for eviction, and a large command can temporarily exceed the threshold. Leave RAM available for persistence buffers and other process memory when choosing `REDIS_MAXMEMORY` and a container limit ([Redis eviction documentation](https://redis.io/docs/latest/develop/reference/eviction/)).

Every value is checked before `redis.conf` is written: the password takes printable characters without space, quotes and backslash; the bind list takes IPv4 and IPv6 addresses separated by single spaces; the port is a number from 1 to 65535; `REDIS_APPENDONLY` is `yes` or `no`; `REDIS_SAVE` is pairs of numbers or `""`; `REDIS_MAXMEMORY` is a number with an optional unit `k`, `kb`, `m`, `mb`, `g` or `gb`; the eviction policy is one of the eight policies accepted by this image. The file of `REDIS_PASSWORD_FILE` must be a regular file, must not be empty and takes the same characters as `REDIS_PASSWORD`; with both variables set the container stops as well. Any other value stops the container with `invalid <VARIABLE>`.

With a Docker secret in a compose file:

```yaml
services:
  redis:
    image: mwaeckerlin/redis
    environment:
      REDIS_PASSWORD_FILE: /run/secrets/redis_password
    secrets:
      - redis_password

secrets:
  redis_password:
    file: ./redis_password.txt
```

### Ports

Redis listens on port `6379` inside the container. The compose file of this repository publishes it on every address of the host, IPv4 and IPv6, as long as `BIND_ADDRESS` is unset or empty. `BIND_ADDRESS` limits it to one address of the host: `127.0.0.1` serves the local machine alone, an IPv6 address stands in brackets, such as `[::1]`. `0.0.0.0` publishes on every IPv4 address and on no IPv6 address. A stack whose clients reach Redis over the Docker network publishes no port at all.

### Persistent data

Persist `/data`, which contains RDB snapshots and the append-only log when `REDIS_APPENDONLY=yes`. Removing this data discards Bayes training, greylist state and rate-limit counters. The server runs as user `redis`, uid 102; a host directory or pre-filled volume must permit that user to write.

### Health check

The image carries a `HEALTHCHECK` (every 30s, timeout 5s, three retries): `/usr/bin/init --healthcheck` sends `AUTH` with the password of `REDIS_PASSWORD` or `REDIS_PASSWORD_FILE` when one is set, then `PING`, and reports healthy only on `PONG`. A compose file or a Swarm stack therefore needs no healthcheck of its own; `depends_on: condition: service_healthy` works as it is. To check by hand:

```bash
docker compose exec redis /usr/bin/init --healthcheck
```

### Client access

The container carries neither `redis-cli` nor a shell, so the client runs in another container or on the host:

```bash
docker run --rm --network <your-net> redis:alpine redis-cli -h redis ping
```

In the default Mailservice stack, Dovecot contains `rspamc`; use it to query Rspamd's controller:

```bash
docker compose exec dovecot rspamc -h rspamd:11334 stat
```

This command reports Rspamd statistics. The default controller trusts the stack's private network. If its trusted addresses are restricted, mount a readable file containing the controller password in Dovecot and pass its container path with `-P`, as described in the [Rspamd client manual](https://github.com/rspamd/rspamd/blob/master/doc/rspamc.1.md#options). The stack does not supply that file by default. For a direct Redis check, use `redis-cli` from a separate client container.

## Development

```bash
npm test
```

The suite includes:

1. **Docs contract** (`tests/docs-contract.sh`) — every feature of [FEATURES.md](FEATURES.md) has a test in [TESTS.md](TESTS.md).
2. **Compose contract** (`tests/compose-contract.sh`) — every port published in `docker-compose.yml` lies on every address of the host unless `BIND_ADDRESS` names one.
3. **Image contract** (`tests/image-contract.sh`) — the image must be headless: no `/bin/sh`, no bash, no busybox, no perl.
4. **Config validation** (`tests/config-validation.sh`) — every malformed value is refused, every valid one accepted.
5. **Resource ownership** (`tests/stack-ownership.sh`) — checks the runner resource ownership, admission locks, private image references and cleanup failures with controlled Docker responses.
6. **Helper users** (`tests/helper-user-contract.sh`) — checks the configured users of helper images and Compose services.
7. **Functional e2e** (`tests/run.sh`, via `tests/docker-compose.yml`)&nbsp;— PING, SET/GET, AOF persistence across a container restart, `REDIS_PASSWORD` enforcement (NOAUTH without, PONG with), the password of `REDIS_PASSWORD_FILE` from a Docker secret, the `allkeys-lfu` default eviction policy, the image's health check (healthy without a compose healthcheck, refused with a wrong password and against a port nobody serves) the uid 102 of the user `redis`, that a `dump.rdb` written by the current `redis:latest` loads, and that the server has the version of `redis:alpine`. The official `redis:alpine` image serves purely as the `redis-cli` client — the image under test ships none on purpose.

## Internals

The image is built in the same stages as `mwaeckerlin/nginx`, `mwaeckerlin/php-fpm`, `mwaeckerlin/opendkim`, `mwaeckerlin/opendmarc` and `mwaeckerlin/rspamd`:

1. **`init`** — compiles `init.cpp` statically with `g++ -static -Os -flto`. The resulting binary reads env, composes `/run/redis/redis.conf` and `execv`s `redis-server`.
2. **`build`** — creates the user `redis` (uid 102), `/data` and `/run/redis` on the Alpine base and takes `redis-server` with its `.so` dependencies from the stage `server`: `FROM redis:alpine`, the official release that `redis:latest` also carries, built on musl. The Alpine package lags behind the official release and cannot load the snapshots a current `redis:latest` writes; the weekly rebuild takes each new release.
3. **runtime** — `FROM mwaeckerlin/scratch`, `COPY --from=build /root/ /`. Runtime image is a few MB. `ENTRYPOINT ["/usr/bin/init"]`.

The build stages, startup and publication are described in [ARCHITECTURE.md](ARCHITECTURE.md).

# Tests

Register of all tests, sorted by the [FEATURES.md](FEATURES.md) number each test covers. `npm test` runs everything; the guard `tests/docs-contract.sh` fails when a feature has no test entry here.

## E2E (`tests/run.sh` against `tests/docker-compose.yml`)

- **F1** `tests/run.sh` › ping, set_get — the server answers and stores and returns a value.
- **F2** `tests/run.sh` › aof_persistence_across_restart — a value survives a container restart.
- **F3** `tests/run.sh` › auth_required_without_password, auth_with_password — a command without `AUTH` is refused, the password works.
- **F12** `tests/run.sh` › auth_with_password_file, password_file_required_without_password, healthcheck_with_password_file, reject_empty_password_file — a server with `REDIS_PASSWORD_FILE` on a Docker secret whose content ends in a line break accepts the password without the line break, refuses a command without `AUTH`, and turns healthy from the image's `HEALTHCHECK`; a secret with nothing but a line break stops the container with `is empty`.
- **F10** `tests/run.sh` › server_is_release_of_redis_alpine — `redis_version` of `INFO server` equals the version of `redis-server --version` in `redis:alpine`.
- **F4** `tests/run.sh` › maxmemory_policy_default — the eviction policy `allkeys-lfu` reaches the server.
- **F8** `tests/run.sh` › image_healthcheck_healthy, healthcheck_with_password, healthcheck_refuses_wrong_password, healthcheck_refuses_closed_port — a service without a compose healthcheck turns healthy from the image's `HEALTHCHECK`; the check passes with the container's password and fails with a wrong one and against a port nobody serves (regression: a bare TCP connect passed with a wrong password).
- **F10** `tests/run.sh` › loads_snapshot_of_redis_latest — `redis:latest` writes `dump.rdb` into a volume, and the image under test, with `REDIS_SAVE="60 1"` and `REDIS_APPENDONLY=no`, starts on it and returns the stored value (regression: Redis 8.8.0 from the Alpine package stopped with «Can't handle RDB format version 15»).
- **F9** `tests/run.sh` › redis_user_uid_102 — `/etc/passwd` of the image gives the user `redis` uid 102.

## Config validation (`tests/config-validation.sh`)

- **F5** reject_password_injection, reject_password_space, reject_bind_injection, reject_bind_bad, reject_port_not_numeric, reject_port_out_of_range, reject_appendonly_bad, reject_save_injection, reject_save_bad, reject_maxmemory_bad, reject_maxmemory_injection, reject_policy_unknown — every malformed value stops the container with `invalid <VARIABLE>` (regression: a line break in `REDIS_PASSWORD` added a directive to `redis.conf`).
- **F1** accept_explicit_values — `REDIS_BIND='0.0.0.0 ::'` and `REDIS_PORT=6380` pass the validation.
- **F2** accept_explicit_values, accept_save_disabled — `REDIS_APPENDONLY=no`, a snapshot schedule and `REDIS_SAVE='""'` pass.
- **F4** accept_explicit_values — `REDIS_MAXMEMORY=256mb` and `REDIS_MAXMEMORY_POLICY=volatile-lru` pass.
- **F5** accept_defaults — the defaults pass.

- **F12** reject_password_file_missing, reject_password_file_content, reject_password_file_directory, reject_password_file_device, reject_password_and_password_file — a missing file, a file whose content holds spaces and line breaks, the directory `/data`, the device `/dev/zero`, and `REDIS_PASSWORD` beside `REDIS_PASSWORD_FILE` stop the container with `invalid REDIS_PASSWORD_FILE`.

## Compose contract (`tests/compose-contract.sh`)

- **F11** docker-compose_ports_bind_address, selftest_fixed_address_detected — every port published in `docker-compose.yml` starts with `${BIND_ADDRESS:+${BIND_ADDRESS:-}:}`, and an entry without it or with a fixed default address is detected.
- **F11** docker-compose_rendered_every_address, docker-compose_renders_without_warning, docker-compose_rendered_bind_address — `docker compose config` renders without a warning, and it renders every port of `docker-compose.yml` without a host address when `BIND_ADDRESS` is unset or empty, which Docker publishes on every IPv4 and IPv6 address, and with exactly the address that `BIND_ADDRESS` names when it is set.

## Image contract

- **F6** `tests/image-contract.sh` › no sh, no bash, no busybox, no perl — the image is headless.

## Workflow contract

- **F7** `tests/pipeline-contract.sh` › test_reads_built_image — no npm script named `test` or `test:*`, no pre or post script and no script they call with `npm run` builds an image, so the test step of the pipeline tests the image of its build step (regression: `npm run build` inside `test:image` built the image a second time and resolved its parent images again).
- **F7** `tests/workflow-contract.sh` of `mwaeckerlin/scratch` — the reusable workflow selects exactly the images a repository publishes; this repository calls it from `.github/workflows/docker.yml`.

## Runner contracts

These contracts check the test tools with synthetic Docker results; they do not replace the real image and E2E checks. Run them with `npm run test:ownership`.

### Stack cleanup

- `tests/stack-ownership.sh` checks the actual runner and cleanup helpers with a fake Docker command. Failed container, volume or network listings, foreign owners, missing owner labels and mixed ownership leave the stack untouched. The volume/network cases include stacks with no containers and a successful cleanup control for owned resources. A held lock prevents a second invocation from changing the stack.
- `tests/stack-ownership.sh` checks that failed initial cleanup stops startup, successful cleanup preserves a successful result, failed final cleanup makes a successful run fail, and an existing failure keeps its exit status. Image lookup failure is distinct from a successful empty listing; cleanup removes only the test image tags it owns.

### Private image checks

- `tests/private-image.sh` builds the product under a private tag derived from the checkout path and holds a lock from build through contract execution and cleanup. Contract commands inspect, create and run that tag. The ownership suite checks the selected image identity, cleanup failures and lock contention; the E2E stack uses its own private images.
- `a_failed_build_that_created_the_tag_removes_it` and `a_failed_lookup_before_the_build_builds_nothing` check registration of the attempted tag before the build. `a_tag_that_existed_before_with_the_same_id_stays` and `a_tag_that_the_build_changed_is_removed` distinguish an unchanged pre-existing image from a tag changed by the build.
- `every_transient_container_carries_the_owner_the_machine_and_the_run_label` checks container commands in the image contract. `a_signal_during_the_contract_removes_the_containers_of_the_run_by_label_and_id_and_the_image` checks that cleanup selects the invocation's containers by their unique run label and removes them by full container ID, then removes the private image.
- `a_failed_lookup_at_the_cleanup_fails_a_green_script_and_removes_nothing` and `a_failed_lookup_at_the_cleanup_keeps_the_status_of_a_red_script` check lookup failures and result preservation. `a_sweep_that_cannot_list_the_containers_fails_a_green_script` and `a_sweep_whose_removal_fails_fails_a_green_script` cover failed container listing and removal.
- `a_signal_during_the_build_removes_the_private_image_and_keeps_the_status` checks TERM during a running build. `a_second_signal_during_the_cleanup_does_not_end_it_and_keeps_the_lock_and_the_status` uses nested timeouts to send TERM during a contract and another TERM during removal. It requires completed removal, the image lock held before and after the second signal, the lock free afterwards and exit `143`.
- `an_int_during_the_build_removes_the_private_image_and_exits_with_130` and `an_int_during_the_contract_removes_the_containers_of_the_run_and_the_image_and_exits_with_130` require exit `130` and private-image cleanup after INT during a build or a selected `--entrypoint` probe. The contract case also requires a sweep by the invocation's label and removal by full container ID.
- `a_second_int_during_the_cleanup_does_not_end_it_and_keeps_the_lock_and_the_status` sends INT during a contract and another INT during removal. It requires completed removal, the image lock held before and after the second INT, the lock free afterwards and exit `130`.
- `a_foreign_tag_of_the_same_family_is_neither_looked_up_nor_removed_while_the_own_tag_is_removed` retains the synthetic `:check-0000beef` tag, records no lookup or removal of that reference and requires removal of the invocation's own private tag.

The private-image handlers exit `130` for INT and `143` for TERM after the running foreground command returns. Cleanup ignores both signals until it finishes. The signal cases exercise TERM and INT with synthetic Docker commands. Image lookup or removal during the controlled build delay leaves an `early` marker and fails the case. The contract cases require the delayed probe's start marker; a container sweep before its `FAKE_RUN_DONE` marker also fails. Each `_wrapped` invocation uses a separate lock directory.

### Helper users

- `tests/helper-user-contract.sh`, run by `npm run test:helpers`, checks the final Dockerfile user and configured Compose user values of helper services. Fixtures prove that a missing user or an explicit root override fails and an explicit unprivileged user passes; the product images remain outside the helper-only rule. The Redis CLI fixture runs as UID 65534.

### Configuration and image probes

- The ownership contract checks configuration acceptance through the real validation script: the isolated probe must exit `1` with empty output. Exit `0`, a signal, another status or unexpected output fails. Image probes label transient containers by invocation. Cleanup discovers that invocation's containers and removes them by checked full container ID.
- **F6** `tests/stack-ownership.sh` exercises Docker statuses `127`, `126`, `125` and `0` through the interpreter probes of `tests/image-contract.sh`. Only `127` proves absence; a runnable program or a failed probe fails the headless check.

Run the full regression with `npm test`; individual groups have their own package.json scripts.

#!/usr/bin/env bash
# Image contract: the shipped image must be headless.
#
# A production image must contain nothing that lets an attacker who
# reaches code execution pivot: no shell, no perl, no busybox. The
# image ships the service binary, its libraries and its configuration
# — nothing else. The check runs the interpreter as the container
# entrypoint: a headless image has no `ls` either, so a missing tool
# must be detected from outside.
#
# Usage: tests/image-contract.sh IMAGE...

set -uo pipefail
source "$(dirname "$0")/private-image.sh"
trap private_exit EXIT

PASS=0
FAIL=0
declare -a FAILED_NAMES

_pass() { PASS=$((PASS + 1)); echo "  PASS  ${1//:check-${PRIVATE_OWNER}/}"; }
_fail() { FAIL=$((FAIL + 1)); FAILED_NAMES+=("${1//:check-${PRIVATE_OWNER}/}"); echo "  FAIL  ${1//:check-${PRIVATE_OWNER}/}: $2"; }

_image_exists() {
    local image="$1"
    if docker image inspect "${image}" > /dev/null 2>&1; then
        return 0
    fi
    _fail "${image}_image_exists" "image not built — run 'npm run build' first"
    return 1
}

_no_interpreter() {
    local image="$1" path="$2" name="$3" status
    shift 3
    docker run --rm --pull=never "${CONTAINER_LABELS[@]}" --entrypoint "${path}" "${image}" "$@" > /dev/null 2>&1
    status=$?
    # docker reports 127 when the program cannot be found; 126 can mean a file
    # that exists but is not executable, and 125 a failure of docker itself, so
    # only 127 shows absence
    case "${status}" in
    0) _fail "${image}_no_${name}" "${path} exists — image is not headless" ;;
    127) _pass "${image}_no_${name}" ;;
    *) _fail "${image}_no_${name}" "docker run ended with status ${status}, so the absence of ${path} was not shown" ;;
    esac
}

echo "==> Image contract: headless images"

# the product name is read under the tag of this checkout
IMAGES=()
for image in "$@"; do
    private_image "${image}" || { echo "FAIL  the image ${image} cannot be built"; exit 1; }
    IMAGES+=("${TESTED}")
done
for image in "${IMAGES[@]}"; do
    _image_exists "${image}" || continue
    _no_interpreter "${image}" /bin/sh      sh      -c :
    _no_interpreter "${image}" /bin/bash    bash    -c :
    _no_interpreter "${image}" /bin/busybox busybox ls /
    _no_interpreter "${image}" /usr/bin/perl perl   -e 1
done

echo ""
echo "==> Image contract results: ${PASS} passed, ${FAIL} failed"
if [[ ${FAIL} -gt 0 ]]; then
    echo "==> Failed contracts: ${FAILED_NAMES[*]}"
    exit 1
fi

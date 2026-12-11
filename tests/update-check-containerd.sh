#!/usr/bin/env bash
# Docker 29/containerd regression fixtures from Nova, verified against registry
# metadata. No Docker daemon, root privileges or network required for this test.
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "${VWCTL_UNDER_TEST:-${ROOT}/vwctl}"
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "${TEST_DIR}"' EXIT
LOCAL_TYPE=application/vnd.oci.image.index.v1+json
CONTAINER_TYPE=application/vnd.oci.image.manifest.v1+json
CONTAINER_PLATFORM=linux/arm64/v8
REMOTE_PLATFORM=linux/arm64
DEFAULT_PLATFORM=linux/arm64
STORE_TYPE=io.containerd.snapshotter.v1
FAIL_STAGE=''
OMIT_MANIFEST=false
BAD_DESCRIPTOR=false
OTHER_MANIFEST="sha256:$(printf 'e%.0s' {1..64})"
REMOTE_INDEX="sha256:$(printf 'f%.0s' {1..64})"

use_fixture() {
    case "$1" in
        vaultwarden)
            IMAGE=vaultwarden/server:latest
            LOCAL_INDEX=sha256:4fe17f415f90087377d37c755e0ea3cf189dcc6794e49cdd2a9adbb4937d9e1f
            LOCAL_MANIFEST=sha256:2c45fafac6673687cfd50408c537e966d89fa6c53f21dc6de6a4ff5c2a175630
            LOCAL_CONFIG=sha256:a36b5e32664d17701912ba5d3fac8755a558e9ede0bf234ebd0a4dae522f25b3
            ;;
        caddy)
            IMAGE=caddy:2
            LOCAL_INDEX=sha256:ba5419d52b77fc3e52d78418342ed27f009d9d36dbae790d12a5dfbbde1b4ab7
            LOCAL_MANIFEST=sha256:9ee998103a2bc0d4392bbe9738b4069da1562d6920b3cd8088cfd098a8270120
            LOCAL_CONFIG=sha256:6e5bf6e6409f03049c41cf4b4c29fbd27b21c8551a900bdbceef3c3a5890b9df
            ;;
    esac
    REMOTE_CONFIG=${LOCAL_CONFIG}
    REMOTE_MANIFEST=${LOCAL_MANIFEST}
}

docker() {
    printf '%s\n' "$*" >>"${TEST_DIR}/calls"
    case "$*" in
        'inspect --format {{.Config.Image}} service') echo "${IMAGE}" ;;
        'inspect --format {{.Image}} service') echo "${LOCAL_INDEX}" ;;
        'image inspect --format {{with .Descriptor}}'*)
            [[ "${!#}" == "${LOCAL_INDEX}" ]] || return 99
            [[ "${FAIL_STAGE}" != descriptor ]] || return 1
            if [[ -n "${LOCAL_TYPE}" ]]; then
                if [[ "${BAD_DESCRIPTOR}" == true ]]; then
                    echo "${LOCAL_TYPE} ${OTHER_MANIFEST}"
                else
                    echo "${LOCAL_TYPE} ${LOCAL_INDEX}"
                fi
            fi ;;
        'inspect --format {{with .ImageManifestDescriptor}}'*)
            [[ "${FAIL_STAGE}" != container ]] || return 1
            [[ "${OMIT_MANIFEST}" == false ]] || return 0
            echo "${CONTAINER_TYPE} ${LOCAL_MANIFEST} ${CONTAINER_PLATFORM}" ;;
        'image inspect --format '*)
            # The default image platform need not be the running container's.
            echo "${DEFAULT_PLATFORM}" ;;
        'info --format '*)
            [[ "${FAIL_STAGE}" != store ]] || return 1
            echo "${STORE_TYPE}" ;;
        'buildx imagetools inspect --raw '*)
            case "${!#}" in
                "${IMAGE}@${LOCAL_MANIFEST}")
                    [[ "${FAIL_STAGE}" != installed_registry ]] || return 1
                    printf '{"config":{"digest":"%s"}}\n' "${LOCAL_CONFIG}" ;;
                "${IMAGE}@${REMOTE_MANIFEST}")
                    [[ "${FAIL_STAGE}" != remote_registry ]] || return 1
                    printf '{"config":{"digest":"%s"}}\n' "${REMOTE_CONFIG}" ;;
                *) return 99 ;;
            esac ;;
        'buildx imagetools inspect --format '*)
            echo "${REMOTE_PLATFORM}" ;;
        'buildx imagetools inspect '*)
            [[ "${!#}" == "${IMAGE}" ]] || return 99
            [[ "${FAIL_STAGE}" != tag_registry ]] || return 1
            printf 'Name: %s\nMediaType: application/vnd.oci.image.index.v1+json\nDigest: %s\nManifests:\n' "${IMAGE}" "${REMOTE_INDEX}"
            printf '  Name: %s@%s\n  Platform: linux/amd64\n' "${IMAGE}" "${OTHER_MANIFEST}"
            printf '  Name: %s@%s\n  Platform: linux/arm64/v8\n' "${IMAGE}" "${REMOTE_MANIFEST}" ;;
        *) printf 'Unexpected invocation: %s\n' "$*" >&2; return 99 ;;
    esac
}

check() {
    local name=$1 expected=$2 output
    UPDATE_CHECK_AVAILABLE=0
    UPDATE_CHECK_UNDETERMINED=0
    : >"${TEST_DIR}/calls"
    check_service_update Test service >"${TEST_DIR}/output"
    output=$(cat "${TEST_DIR}/output")
    [[ "${output}" == *"${expected}"* ]] || { printf 'FAIL: %s\n%s\n' "${name}" "${output}" >&2; exit 1; }
    case "${expected}" in
        '[ OK ]') [[ ${UPDATE_CHECK_AVAILABLE} == 0 && ${UPDATE_CHECK_UNDETERMINED} == 0 ]] ;;
        '[UPDATE]')
            [[ ${UPDATE_CHECK_AVAILABLE} == 1 && ${UPDATE_CHECK_UNDETERMINED} == 0 ]]
            grep -Fq "local config:  ${LOCAL_CONFIG}" "${TEST_DIR}/output"
            grep -Fq "remote config: ${REMOTE_CONFIG}" "${TEST_DIR}/output"
            ;;
        '[WARN]') [[ ${UPDATE_CHECK_AVAILABLE} == 0 && ${UPDATE_CHECK_UNDETERMINED} == 1 ]] ;;
    esac
    ! grep -Eq 'pull|compose up|docker run' "${TEST_DIR}/calls"
    if [[ "${expected}" != '[WARN]' ]]; then
        grep -Fxq "buildx imagetools inspect --raw ${IMAGE}@${LOCAL_MANIFEST}" "${TEST_DIR}/calls"
        # An index ID must never be treated as a config or read as a manifest.
        if [[ "${LOCAL_TYPE}" == application/vnd.oci.image.index.v1+json ]]; then
            ! grep -Fq "inspect --raw ${IMAGE}@${LOCAL_INDEX}" "${TEST_DIR}/calls"
        fi
    fi
    printf 'PASS: %s\n' "${name}"
}

for fixture in vaultwarden caddy; do
    use_fixture "${fixture}"
    check "Nova ${fixture}: current image with index ID" '[ OK ]'
    REMOTE_MANIFEST=${OTHER_MANIFEST}
    REMOTE_CONFIG="sha256:$(printf 'b%.0s' {1..64})"
    check "Nova ${fixture}: actual platform config update" '[UPDATE]'
    REMOTE_CONFIG=${LOCAL_CONFIG}
    check "Nova ${fixture}: changed manifest, unchanged config" '[ OK ]'
done
use_fixture caddy
DEFAULT_PLATFORM=linux/amd64
check 'container platform wins over default image platform' '[ OK ]'
DEFAULT_PLATFORM=linux/arm64
LOCAL_TYPE=application/vnd.oci.image.manifest.v1+json
LOCAL_INDEX=${LOCAL_MANIFEST}
check 'containerd manifest target type also resolves config' '[ OK ]'
LOCAL_TYPE=application/vnd.oci.image.index.v1+json
LOCAL_TYPE=''
check 'older API without Descriptor: containerd detected through Docker info' '[ OK ]'
OMIT_MANIFEST=true
check 'missing container manifest: unknown, never assume config ID' '[WARN]'
OMIT_MANIFEST=false
STORE_TYPE=unsupported
check 'unknown storage backend' '[WARN]'
STORE_TYPE=io.containerd.snapshotter.v1
LOCAL_TYPE=application/vnd.oci.image.index.v1+json
for FAIL_STAGE in descriptor container installed_registry tag_registry; do
    check "containerd metadata failure: ${FAIL_STAGE}" '[WARN]'
done
FAIL_STAGE=''
REMOTE_MANIFEST=${OTHER_MANIFEST}
FAIL_STAGE=remote_registry
check 'new manifest metadata unavailable' '[WARN]'
FAIL_STAGE=''
BAD_DESCRIPTOR=true
check 'image descriptor differs from running image ID' '[WARN]'
BAD_DESCRIPTOR=false
CONTAINER_TYPE=application/vnd.oci.image.index.v1+json
check 'container descriptor is not a platform manifest' '[WARN]'
CONTAINER_TYPE=application/vnd.oci.image.manifest.v1+json
CONTAINER_PLATFORM='/'
check 'container platform missing' '[WARN]'
CONTAINER_PLATFORM=linux/arm64
REMOTE_PLATFORM=linux/amd64
check 'manifest config platform mismatch' '[WARN]'

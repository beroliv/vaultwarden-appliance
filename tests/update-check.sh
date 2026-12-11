#!/usr/bin/env bash
# Offline regression checks: no Docker daemon, registry or root required.
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "${ROOT}/vwctl"
D=$(printf 'd%.0s' {1..64})
C=$(printf 'c%.0s' {1..64})
A=$(printf 'a%.0s' {1..64})
B=$(printf 'b%.0s' {1..64})
LOCAL_ID="sha256:${C}"
REMOTE_ID="${LOCAL_ID}"
LOCAL_PLATFORM=linux/arm64
REMOTE_PLATFORM=linux/arm64/v8
MODE=index
MANIFEST_TYPE=application/vnd.oci.image.manifest.v1+json
INDEX_TYPE=application/vnd.oci.image.index.v1+json
BUILDX_AVAILABLE=true
PRETTY=false
FAIL_STAGE=''
LOG=$(mktemp)
trap 'rm -f -- "${LOG}" "${LOG}.out"' EXIT

docker() {
    printf '%s\n' "$*" >>"${LOG}"
    case "$*" in
        'inspect --format {{.Config.Image}} caddy') echo caddy:2 ;;
        'inspect --format {{.Image}} caddy') echo "${LOCAL_ID}" ;;
        'image inspect --format {{range .RepoDigests}}{{println .}}{{end}} '*)
            # Installed platform manifest; remote top-level index is different.
            echo "caddy@sha256:${A}" ;;
        'image inspect --format {{with .Descriptor}}'*)
            [[ "${FAIL_STAGE}" != descriptor ]] || return 1
            ;;
        'info --format '*)
            [[ "${FAIL_STAGE}" != store ]] || return 1
            ;;
        'image inspect --format '*)
            [[ "${!#}" == "${LOCAL_ID}" ]] || return 99
            [[ "${FAIL_STAGE}" != local ]] || return 1
            echo "${LOCAL_PLATFORM}" ;;
        'exec caddy caddy version') echo 'v2.11.9 h1:example' ;;
        'buildx version') [[ "${BUILDX_AVAILABLE}" == true ]] ;;
        'buildx imagetools inspect --raw '*)
            [[ "${FAIL_STAGE}" != raw ]] || { echo '{"config":'; return 1; }
            if [[ "${MODE}" == malformed ]]; then echo '{"layers":[{"digest":"sha256:'"${C}"'"}]}'; return; fi
            if [[ "${PRETTY}" == true ]]; then
                printf '{\n  "config": {\n    "digest": "%s"\n  },\n  "layers": []\n}\n' "${REMOTE_ID}"
                return
            fi
            # Compact, reordered JSON with misleading nested/string contents.
            printf '{"annotations":{"text":"config \\" { digest }"},"layers":[{"digest":"sha256:%s"}],"config":{"size":123,"digest":"%s","mediaType":"application/vnd.oci.image.config.v1+json"},"schemaVersion":2}\n' "${B}" "${REMOTE_ID}"
            ;;
        'buildx imagetools inspect --format '*)
            [[ "${FAIL_STAGE}" != platform ]] || return 1
            echo "${REMOTE_PLATFORM}" ;;
        'buildx imagetools inspect '*)
            [[ "${FAIL_STAGE}" != registry ]] || { echo "Digest: sha256:${D}"; return 1; }
            printf 'Name: docker.io/library/caddy:2\nMediaType: '
            if [[ "${MODE}" == single ]]; then
                printf '%s\nDigest: sha256:%s\n' "${MANIFEST_TYPE}" "${A}"
            else
                printf '%s\nDigest: sha256:%s\n\nManifests:\n' "${INDEX_TYPE}" "${D}"
                printf '  Name: docker.io/library/caddy:2@sha256:%s\n  MediaType: application/vnd.oci.image.manifest.v1+json\n  Platform: linux/amd64\n' "${B}"
                printf '  Name: docker.io/library/caddy:2@sha256:%s\n  MediaType: application/vnd.oci.image.manifest.v1+json\n  Platform: linux/arm64/v8\n' "${A}"
                printf '  Name: docker.io/library/caddy:2@sha256:%s\n  Platform: unknown/unknown\n' "${D}"
                if [[ "${MODE}" == ambiguous ]]; then
                    printf '  Name: docker.io/library/caddy:2@sha256:%s\n  Platform: linux/arm64\n' "${B}"
                fi
            fi ;;
        *) printf 'Unexpected Docker invocation: %s\n' "$*" >&2; return 99 ;;
    esac
}

check() {
    local name=$1 expected=$2 output
    UPDATE_CHECK_AVAILABLE=0
    UPDATE_CHECK_UNDETERMINED=0
    : >"${LOG}"
    check_service_update Caddy caddy >"${LOG}.out"
    output=$(cat "${LOG}.out")
    rm -f "${LOG}.out"
    if [[ "${output}" != *"${expected}"* ]]; then
        printf 'FAIL: %s\n%s\n' "${name}" "${output}" >&2
        exit 1
    fi
    case "${expected}" in
        '[ OK ]') [[ ${UPDATE_CHECK_AVAILABLE} == 0 && ${UPDATE_CHECK_UNDETERMINED} == 0 ]] ;;
        '[UPDATE]') [[ ${UPDATE_CHECK_AVAILABLE} == 1 && ${UPDATE_CHECK_UNDETERMINED} == 0 ]] ;;
        '[WARN]') [[ ${UPDATE_CHECK_AVAILABLE} == 0 && ${UPDATE_CHECK_UNDETERMINED} == 1 ]] ;;
    esac
    ! grep -Eq 'pull|compose up|docker run' "${LOG}"
    if [[ "${expected}" != '[WARN]' ]]; then
        [[ "${output}" == *') Ver. 2.11.9'* ]]
        # All follow-up reads must use the selected manifest, never the tag.
        local selected=${A}
        if [[ "${MODE}" != single && "${LOCAL_PLATFORM}" == linux/amd64 ]]; then selected=${B}; fi
        grep -Fxq "buildx imagetools inspect --raw caddy:2@sha256:${selected}" "${LOG}"
        grep -Eq 'inspect --format .* caddy:2@sha256:[a-f0-9]{64}$' "${LOG}"
    fi
    printf 'PASS: %s\n' "${name}"
}

check 'current ARM64 image, platform RepoDigest differs from index' '[ OK ]'
REMOTE_ID="sha256:${B}"
check 'outdated ARM64 image' '[UPDATE]'
REMOTE_ID="${LOCAL_ID}"
D=$(printf 'e%.0s' {1..64})
check 'changed index/other architectures, same ARM64 config' '[ OK ]'
PRETTY=true
check 'pretty-printed manifest config' '[ OK ]'
PRETTY=false
INDEX_TYPE=application/vnd.docker.distribution.manifest.list.v2+json
check 'Docker schema-2 manifest list' '[ OK ]'
INDEX_TYPE=application/vnd.oci.image.index.v1+json
LOCAL_PLATFORM=linux/amd64
REMOTE_PLATFORM=linux/amd64
check 'current AMD64 image' '[ OK ]'
REMOTE_ID="sha256:${B}"
check 'outdated AMD64 image' '[UPDATE]'
REMOTE_ID="${LOCAL_ID}"
LOCAL_PLATFORM=linux/arm64/v8
REMOTE_PLATFORM=linux/arm64
check 'ARM64 v8 normalization both directions' '[ OK ]'
MODE=single
check 'single manifest, current image' '[ OK ]'
MANIFEST_TYPE=application/vnd.docker.distribution.manifest.v2+json
check 'Docker schema-2 single manifest' '[ OK ]'
MANIFEST_TYPE=application/vnd.oci.image.manifest.v1+json
REMOTE_ID="sha256:${B}"
check 'single manifest, outdated image' '[UPDATE]'
REMOTE_PLATFORM=linux/amd64
check 'single manifest for wrong architecture' '[WARN]'
REMOTE_PLATFORM=linux/arm64
REMOTE_ID="${LOCAL_ID}"
MODE=index
LOCAL_PLATFORM=linux/riscv64
check 'platform absent from index' '[WARN]'
LOCAL_PLATFORM=linux/arm64
MODE=ambiguous
check 'ambiguous platform manifests' '[WARN]'
MODE=malformed
check 'missing config digest, layer digest must not be used' '[WARN]'
MODE=index
for FAIL_STAGE in registry raw platform local descriptor store; do
    check "metadata failure: ${FAIL_STAGE}" '[WARN]'
done
FAIL_STAGE=''
REMOTE_ID="sha256:bad"
check 'invalid remote config digest' '[WARN]'
REMOTE_ID="${LOCAL_ID}"
LOCAL_PLATFORM='/'
check 'missing local platform' '[WARN]'
LOCAL_PLATFORM=linux/arm64
LOCAL_ID=invalid
check 'invalid local image ID' '[WARN]'

# Exercise the public check's aggregation/exit status without an appliance.
require_appliance() { :; }
require_docker() { :; }
configured_service_image() { echo caddy:2; }
LOCAL_ID="sha256:${C}"
# The mock deliberately knows only the Caddy container: check aggregation by
# invoking the service logic twice while retaining the command's counters.
original_check=$(declare -f check_service_update)
eval "${original_check/check_service_update ()/service_check ()}"
check_service_update() { service_check "$1" caddy; }
FAIL_STAGE=registry
if command_update_check >"${LOG}.out" 2>&1; then
    echo 'FAIL: unknown results must return nonzero' >&2
    exit 1
fi
[[ ${UPDATE_CHECK_UNDETERMINED} == 2 && ${UPDATE_CHECK_AVAILABLE} == 0 ]]
! grep -q 'all configured images are up to date' "${LOG}.out"
FAIL_STAGE=''
command_update_check >"${LOG}.out" 2>&1
grep -q 'all configured images are up to date' "${LOG}.out"
printf 'PASS: public check aggregates unknown/current results correctly\n'
BUILDX_AVAILABLE=false
if command_update_check >"${LOG}.out" 2>&1; then
    echo 'FAIL: missing Buildx must return nonzero' >&2
    exit 1
fi
grep -q 'Buildx is unavailable' "${LOG}.out"
printf 'PASS: missing Buildx fails the check\n'

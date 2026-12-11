#!/usr/bin/env bash
# Destructive operations are simulated and recorded; no Docker daemon required.
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "${ROOT}/vwctl"
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "${TEST_DIR}"' EXIT
declare -A CONTAINERS=() IMAGES=() REFERENCES=()
for n in {1..9}; do
    printf -v "C${n}" '%064x' "${n}"
    printf -v "I${n}" 'sha256:%064x' "$((n + 100))"
done
CONTAINERS[${C1}]=$'/vaultwarden\nexited\n/opt/vaultwarden\nvaultwarden\nvaultwarden/server:latest\nbind|/opt/vaultwarden/data/vaultwarden|/data'
CONTAINERS[${C2}]=$'/caddy\nrunning\n/opt/vaultwarden\ncaddy\ncaddy:2\nbind|/opt/vaultwarden/Caddyfile|/etc/caddy/Caddyfile\nbind|/opt/vaultwarden/data/caddy/data|/data\nbind|/opt/vaultwarden/data/caddy/config|/config'
CONTAINERS[${C3}]="${CONTAINERS[${C1}]/\/vaultwarden$'\n'/\/obsolete_vaultwarden$'\n'}"
CONTAINERS[${C4}]="${CONTAINERS[${C3}]/$'\n/opt/vaultwarden\n'/$'\n/opt/other\n'}"
CONTAINERS[${C4}]="${CONTAINERS[${C4}]/obsolete_vaultwarden/foreign_vaultwarden}"
CONTAINERS[${C5}]="${CONTAINERS[${C3}]/bind|\/opt\/vaultwarden\/data\/vaultwarden|\/data/volume|important-data|\/data}"
CONTAINERS[${C5}]="${CONTAINERS[${C5}]/obsolete_vaultwarden/volume_container}"
CONTAINERS[${C6}]="${CONTAINERS[${C2}]/\/caddy$'\n'/\/obsolete_caddy$'\n'}"
CONTAINERS[${C6}]="${CONTAINERS[${C6}]/$'\nrunning\n'/$'\nexited\n'}"
CONTAINERS[${C7}]="${CONTAINERS[${C3}]/obsolete_vaultwarden/created_container}"
CONTAINERS[${C7}]="${CONTAINERS[${C7}]/$'\nexited\n'/$'\ncreated\n'}"
CONTAINERS[${C8}]="${CONTAINERS[${C3}]/obsolete_vaultwarden/container_with_changes}"
IMAGES[${I1}]=vaultwarden/server:latest
IMAGES[${I2}]=caddy:2
IMAGES[${I3}]="vaultwarden/server@${I3}"
IMAGES[${I4}]="caddy:2.10.0"$'\n'"caddy@${I4}"
IMAGES[${I5}]=nginx:latest
IMAGES[${I6}]="vaultwarden/server:old-needed"$'\n'"vaultwarden/server@${I6}"
IMAGES[${I7}]=''
IMAGES[${I8}]=$'caddy:custom\nother-project/custom:latest\n'"caddy@${I8}"
IMAGES[${I9}]=caddy:local-build
REFERENCES[${I1}]=${C1}
REFERENCES[${I2}]=${C2}
REFERENCES[${I3}]=${C3}
REFERENCES[${I6}]=${C1}
CONFIRM=yes
CHANGE=''
FAIL=''
require_root() { echo root >>"${TEST_DIR}/guards"; }
require_operation_lock() { echo lock >>"${TEST_DIR}/guards"; }
require_appliance() { :; }
require_docker() { :; }
configured_service_image() {
    case "$1" in vaultwarden) echo vaultwarden/server:latest ;; caddy) echo caddy:2 ;; esac
}
cleanup_confirm() {
    touch "${TEST_DIR}/confirmed"
    case "${CONFIRM}" in yes) return 0 ;; no) return 1 ;; *) return 2 ;; esac
}

docker() {
    printf '%s\n' "$*" >>"${TEST_DIR}/calls"
    case "$*" in
        'container ls --all --quiet --no-trunc') printf '%s\n' "${!CONTAINERS[@]}" ;;
        'container ls --all --quiet --no-trunc --filter ancestor='*)
            [[ "${FAIL}" != references ]] || return 1
            local image=${!#} container
            image=${image#ancestor=}
            for container in ${REFERENCES[${image}]:-}; do
                [[ -e "${TEST_DIR}/deleted-${container}" ]] || printf '%s\n' "${container}"
            done
            if [[ -e "${TEST_DIR}/confirmed" && "${CHANGE}" == referenced && "${image}" == "${I4}" ]]; then echo "${C4}"; fi ;;
        'container diff '*)
            [[ "${FAIL}" != diff ]] || return 1
            if [[ "$3" == "${C8}" || ( -e "${TEST_DIR}/confirmed" && "${CHANGE}" == layer && "$3" == "${C3}" ) ]]; then
                echo 'A /important-file'
            fi ;;
        'container inspect --format '*)
            [[ "${FAIL}" != inspect ]] || return 1
            local id=${!#} output
            output=${CONTAINERS[${id}]}
            if [[ -e "${TEST_DIR}/confirmed" && "${CHANGE}" == started && "${id}" == "${C3}" ]]; then
                output=${output/$'\nexited\n'/$'\nrunning\n'}
            fi
            printf '%s\n' "${output}" ;;
        'image ls --all --quiet --no-trunc') printf '%s\n' "${!IMAGES[@]}" ;;
        'image inspect --format {{.Id}} vaultwarden/server:latest') echo "${I1}" ;;
        'image inspect --format {{.Id}} caddy:2')
            if [[ -e "${TEST_DIR}/confirmed" && "${CHANGE}" == configured ]]; then echo "${I4}"; else echo "${I2}"; fi ;;
        'image inspect --format {{range .RepoTags}}'*) printf '%s\n' "${IMAGES[${!#}]}" ;;
        'container rm '*)
            [[ $# == 3 ]] || return 99
            [[ "${FAIL}" != remove ]] || return 1
            echo "container ${3}" >>"${TEST_DIR}/removed"
            touch "${TEST_DIR}/deleted-${3}" ;;
        'image rm --no-prune '*)
            [[ $# == 4 ]] || return 99
            echo "image ${4}" >>"${TEST_DIR}/removed" ;;
        *) printf 'Unexpected Docker call: %s\n' "$*" >&2; return 99 ;;
    esac
}

reset_run() {
    rm -f -- "${TEST_DIR}"/deleted-* "${TEST_DIR}/confirmed"
    : >"${TEST_DIR}/removed"
    : >"${TEST_DIR}/guards"
    : >"${TEST_DIR}/calls"
    CHANGE=''
    FAIL=''
    CONFIRM=yes
}

reset_run
command_cleanup check >"${TEST_DIR}/output"
grep -q 'Candidates: 2 container(s), 2 image(s).' "${TEST_DIR}/output"
[[ ! -s "${TEST_DIR}/removed" && ! -s "${TEST_DIR}/guards" && ! -e "${TEST_DIR}/confirmed" ]]
printf 'PASS: preview selects only safe obsolete appliance resources, without mutation\n'

reset_run
CONFIRM=no
command_cleanup >"${TEST_DIR}/output"
[[ ! -s "${TEST_DIR}/removed" ]]
grep -q 'Cleanup cancelled' "${TEST_DIR}/output"
printf 'PASS: decline removes nothing\n'

reset_run
command_cleanup >"${TEST_DIR}/output"
[[ $(wc -l <"${TEST_DIR}/removed") == 4 ]]
for expected in "container ${C3}" "container ${C6}" "image ${I3}" "image ${I4}"; do
    grep -Fxq "${expected}" "${TEST_DIR}/removed"
done
grep -Fxq root "${TEST_DIR}/guards"
grep -Fxq lock "${TEST_DIR}/guards"
if grep -v 'image rm --no-prune ' "${TEST_DIR}/calls" | grep -Eq 'prune|--force|--volumes|volume rm|network rm|builder'; then
    echo 'FAIL: cleanup broadened deletion scope' >&2
    exit 1
fi
printf 'PASS: confirmed cleanup removes only approved IDs, with root/lock and no forced deletion\n'

for change in started layer referenced configured; do
    reset_run
    CHANGE=${change}
    command_cleanup >"${TEST_DIR}/output"
    case "${change}" in
        started|layer)
            ! grep -Fq "${C3}" "${TEST_DIR}/removed"
            ! grep -Fq "${I3}" "${TEST_DIR}/removed" ;;
        referenced|configured) ! grep -Fq "${I4}" "${TEST_DIR}/removed" ;;
    esac
    printf 'PASS: revalidation preserves resources when %s after preview\n' "${change}"
done

for failure in inspect diff references remove; do
    reset_run
    FAIL=${failure}
    if ( command_cleanup ) >"${TEST_DIR}/output" 2>&1; then
        echo "FAIL: ${failure} must stop cleanup" >&2
        exit 1
    fi
    [[ ! -s "${TEST_DIR}/removed" ]]
    printf 'PASS: %s failure stops cleanup\n' "${failure}"
done

reset_run
CONFIRM=eof
if ( command_cleanup ) >"${TEST_DIR}/output" 2>&1; then exit 1; fi
[[ ! -s "${TEST_DIR}/removed" ]]
printf 'PASS: failed confirmation removes nothing\n'

reset_run
# Leave only main containers and their configured images: stopped is not obsolete.
CONTAINERS=( [${C1}]="${CONTAINERS[${C1}]}" [${C2}]="${CONTAINERS[${C2}]}" )
IMAGES=( [${I1}]="${IMAGES[${I1}]}" [${I2}]="${IMAGES[${I2}]}" )
command_cleanup >"${TEST_DIR}/output"
grep -q 'Nothing safe to clean up' "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/confirmed" && ! -s "${TEST_DIR}/removed" ]]
printf 'PASS: empty cleanup preserves stopped main containers and does not prompt\n'

# Verify that the appended menu entry uses the established sudo route.
menu_run_root_command() { echo "$*" >"${TEST_DIR}/menu-action"; }
printf '16\n0\n' | interactive_menu >"${TEST_DIR}/output"
grep -Fxq cleanup "${TEST_DIR}/menu-action"
printf 'PASS: menu item 16 delegates cleanup through existing privilege handling\n'

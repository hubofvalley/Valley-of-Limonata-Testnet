#!/usr/bin/env bash
set -euo pipefail

installer="resources/limonata_node_install_testnet.sh"
manifest="VERSIONS.json"
expected_sha="bb76a6d8abbb1bdeaa41d92811066b16bd6a48f58f7136e3fcb71226b6af4569"

fail() { echo "FAIL: $*" >&2; exit 1; }

grep -Fq "readonly LIMONATA_GENESIS_SHA256=\"$expected_sha\"" "$installer" || fail "installer genesis pin missing"
grep -Fq 'readonly LIMONATA_GENESIS_URL="https://limonata.xyz/genesis.json"' "$installer" || fail "genesis source unpinned"
jq -e --arg sha "$expected_sha" '.network_facts.genesis_sha256 == $sha' "$manifest" >/dev/null || fail "manifest/installer digest mismatch"
! grep -Fq 'curl -fsSL https://limonata.xyz/genesis.json -o "$LIMONATA_HOME/config/genesis.json"' "$installer" || fail "mutable genesis written directly into node home"

# The download, verification gate and install must run in that order.
line_of() { grep -nF "$1" "$installer" | head -n 1 | cut -d: -f1; }
fetch_line=$(line_of '"$LIMONATA_GENESIS_URL" -o "$GENESIS_CANDIDATE"')
verify_line=$(line_of 'if ! verify_genesis_candidate "$GENESIS_CANDIDATE"; then')
install_line=$(line_of 'install -m 0644 "$GENESIS_CANDIDATE" "$LIMONATA_HOME/config/genesis.json"')
validate_line=$(line_of '"$LIMONATA_BIN" --home "$LIMONATA_HOME" genesis validate-genesis')
cosmovisor_line=$(grep -n '^install_cosmovisor$' "$installer" | head -n 1 | cut -d: -f1)
binary_line=$(line_of 'install -m 0755 "$STAGED_BINARY" "$LIMONATA_BIN"')
init_line=$(line_of '"$LIMONATA_BIN" --home "$LIMONATA_HOME" init')
[[ "$fetch_line" =~ ^[0-9]+$ && "$verify_line" =~ ^[0-9]+$ && "$cosmovisor_line" =~ ^[0-9]+$ && "$binary_line" =~ ^[0-9]+$ && "$init_line" =~ ^[0-9]+$ && "$install_line" =~ ^[0-9]+$ && "$validate_line" =~ ^[0-9]+$ ]] || fail "genesis provenance sequence missing"
((fetch_line < verify_line && verify_line < cosmovisor_line && cosmovisor_line < binary_line && binary_line < init_line && init_line < install_line && install_line < validate_line)) || fail "genesis was fetched or validated after executable installation or node initialization"

# Full prerequisite setup and profile writes must follow the genesis gate.
full_apt_line=$(line_of 'sudo apt install -y curl git jq bc build-essential')
mkdir_line=$(line_of 'mkdir -p "$LIMONATA_BIN_DIR"')
profile_line=$(line_of '>> "$HOME/.bash_profile"')
((verify_line < full_apt_line && verify_line < mkdir_line && verify_line < profile_line)) || fail "host setup precedes genesis verification"

# Extract and execute only the small pure validation helper; never source the
# interactive installer, open a node home or contact a network.
helper=$(awk '/^verify_genesis_candidate\(\) \{/ {inside=1} inside {print} inside && /^}/ {exit}' "$installer")
[[ "$helper" == *'verify_genesis_candidate()'* ]] || fail "helper not found"
eval "$helper"

temp_dir=$(mktemp -d)
trap 'rm -rf "$temp_dir"' EXIT

# Until a testnet-specific replacement is reviewed, the public metadata must
# not advertise the former wrong-chain URLs. Preserve the existing UNKNOWN
# string convention and the independent genesis digest check above.
check_network_metadata() {
    jq -e '
        .verification_status == "needs_live_verification" and
        .network_facts.genesis_url == "UNKNOWN" and
        .network_facts.public_rpc == "UNKNOWN"
    ' "$1" >/dev/null
}
check_network_metadata "$manifest" || fail "unverified network URLs advertised as testnet facts"
for field in genesis_url public_rpc; do
    jq --arg field "$field" '.network_facts[$field] = "https://example.invalid"' "$manifest" > "$temp_dir/stale-manifest.json"
    if check_network_metadata "$temp_dir/stale-manifest.json"; then
        fail "unverified $field accepted by metadata contract"
    fi
done
printf '{"chain_id":"limonata_10777-1"}\n' > "$temp_dir/valid.json"
LIMONATA_GENESIS_SHA256=$(sha256sum "$temp_dir/valid.json" | awk '{print $1}')
verify_genesis_candidate "$temp_dir/valid.json" || fail "valid genesis rejected"

printf 'changed\n' >> "$temp_dir/valid.json"
if verify_genesis_candidate "$temp_dir/valid.json" > "$temp_dir/output" 2>&1; then
    fail "modified genesis accepted"
fi
grep -Fq 'Pinned genesis SHA256 mismatch' "$temp_dir/output" || fail "digest rejection not explained"

# Current mutable upstream URL serves a different chain. This must fail on
# provenance, not silently stage a mainnet genesis for the testnet installer.
printf '{"chain_id":"limonata_20777-1"}\n' > "$temp_dir/mainnet.json"
LIMONATA_GENESIS_SHA256="$expected_sha"
if verify_genesis_candidate "$temp_dir/mainnet.json" > "$temp_dir/output" 2>&1; then
    fail "mainnet genesis accepted by testnet installer"
fi
grep -Fq 'Pinned genesis SHA256 mismatch' "$temp_dir/output" || fail "wrong-network digest mismatch not explained"
grep -Fq 'reviewed testnet source' "$temp_dir/output" || fail "operator guidance missing on upstream genesis transition"

printf '{"chain_id":"unexpected-chain"}\n' > "$temp_dir/wrong-chain.json"
LIMONATA_GENESIS_SHA256=$(sha256sum "$temp_dir/wrong-chain.json" | awk '{print $1}')
if verify_genesis_candidate "$temp_dir/wrong-chain.json" > "$temp_dir/output" 2>&1; then
    fail "wrong-chain genesis accepted despite matching candidate digest"
fi
grep -Fq 'Genesis chain-id mismatch' "$temp_dir/output" || fail "chain rejection not explained"

printf '{invalid json' > "$temp_dir/malformed.json"
LIMONATA_GENESIS_SHA256=$(sha256sum "$temp_dir/malformed.json" | awk '{print $1}')
if verify_genesis_candidate "$temp_dir/malformed.json" > "$temp_dir/output" 2>&1; then
    fail "malformed genesis accepted"
fi
grep -Fq 'Malformed genesis JSON' "$temp_dir/output" || fail "JSON rejection not explained"

if verify_genesis_candidate "$temp_dir/missing.json" > "$temp_dir/output" 2>&1; then
    fail "missing genesis accepted"
fi
# Execute only the preflight/setup fragment with fake package and network
# functions and an isolated HOME. No installer, real sudo, or network access.
# Stop immediately after the profile-write conditional, before binary setup.
awk '/^# Only bootstrap the tools needed for genesis verification/{inside=1} inside{print} inside && />> "\$HOME\/\.bash_profile"/{profile=1} profile && /^fi$/{exit}' "$installer" > "$temp_dir/setup.sh"
grep -Fq '>> "$HOME/.bash_profile"' "$temp_dir/setup.sh" || fail "setup fragment missing"
cat > "$temp_dir/runner.sh" <<'RUNNER'
#!/usr/bin/env bash
set -euo pipefail
LIMONATA_GENESIS_URL=https://example.invalid/genesis.json
LIMONATA_GENESIS_SHA256=$(sha256sum "$case_dir/valid.json" | awk '{print $1}')
command() {
    if [ "$mode" = missing ] && [ "$*" = '-v jq' ]; then return 1; fi
    builtin command "$@"
}
sudo() {
    printf '%s\n' "$*" >> "$case_dir/apt.log"
    if [ "$outcome" = bootstrap_failed ]; then return 1; fi
}
curl() {
    case "$outcome" in
        valid|wrong) cp "$case_dir/$outcome.json" "$4" ;;
        failed) return 22 ;;
        complete_failed) cp "$case_dir/valid.json" "$4"; return 22 ;;
        *) return 99 ;;
    esac
}
# shellcheck disable=SC1090
source "$fragment"
RUNNER
for mode in ready missing; do
    for outcome in valid wrong failed complete_failed bootstrap_failed; do
        if [ "$outcome" = bootstrap_failed ] && [ "$mode" = ready ]; then continue; fi
        case_dir="$temp_dir/$mode-$outcome"
        mkdir -p "$case_dir/home"
        printf '{"chain_id":"limonata_10777-1"}\n' > "$case_dir/valid.json"
        printf '{"chain_id":"limonata_20777-1"}\n' > "$case_dir/wrong.json"
        if HOME="$case_dir/home" LIMONATA_BIN_DIR="$case_dir/home/go/bin" \
            mode="$mode" outcome="$outcome" case_dir="$case_dir" fragment="$temp_dir/setup.sh" \
            /bin/bash "$temp_dir/runner.sh" > "$case_dir/output" 2>&1; then
            [ "$outcome" = valid ] || fail "setup accepted $mode/$outcome genesis"
            [ -d "$case_dir/home/go/bin" ] && [ -f "$case_dir/home/.bash_profile" ] || fail "verified setup did not prepare operator paths"
            grep -Fq 'apt install -y curl git jq bc build-essential' "$case_dir/apt.log" || fail "verified setup skipped full prerequisites"
        else
            [ "$outcome" != valid ] || { cat "$case_dir/output"; fail "valid $mode setup refused"; }
            [ ! -e "$case_dir/home/go" ] && [ ! -e "$case_dir/home/.bash_profile" ] || fail "rejected genesis modified operator paths"
            if [ "$mode" = ready ]; then
                [ ! -e "$case_dir/apt.log" ] || fail "rejected genesis invoked package manager with tools available"
            elif [ "$outcome" = bootstrap_failed ]; then
                [ "$(cat "$case_dir/apt.log")" = 'apt update -y' ] || fail "failed bootstrap continued package setup"
            else
                [ "$(cat "$case_dir/apt.log")" = $'apt update -y\napt install -y curl jq ca-certificates' ] || fail "rejected genesis installed non-bootstrap prerequisites"
            fi
        fi
    done
done

echo "Genesis provenance conformance and negative fixtures passed."

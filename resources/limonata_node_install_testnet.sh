#!/bin/bash

set -euo pipefail

if [ -z "${HOME:-}" ] || [ "$HOME" = "/" ]; then
    echo "Refusing installation because HOME is empty or unsafe: ${HOME:-<unset>}"
    exit 1
fi

if [ "$(uname -s)" != "Linux" ] || [ "$(uname -m)" != "x86_64" ]; then
    echo "This installer supports Linux x86_64 (AMD64) only."
    exit 1
fi

readonly LIMONATA_RELEASE="limonata-v0.3.6"
readonly LIMONATA_RELEASE_COMMIT="effa377d673fc6f0fb307a78ca54e037e53060f7"
readonly LIMONATA_ARTIFACT="limonatad-linux-amd64.tar.gz"
readonly LIMONATA_ARTIFACT_SHA256="39ff376963498de120604c273d50751afc005ebeec9cbcca88c0f732eff56125"
readonly LIMONATA_SIGNING_KEY_FINGERPRINT="A45380198F390AF69126AE12E4ECEC477C1735FB"
readonly LIMONATA_REPO="https://github.com/Limonata-Blockchain/limonata.git"
readonly LIMONATA_RELEASE_BASE="https://github.com/Limonata-Blockchain/limonata/releases/download/${LIMONATA_RELEASE}"
readonly LIMONATA_GENESIS_URL="https://limonata.xyz/genesis.json"
readonly LIMONATA_GENESIS_SHA256="bb76a6d8abbb1bdeaa41d92811066b16bd6a48f58f7136e3fcb71226b6af4569"
readonly COSMOVISOR_VERSION="v1.7.3"
readonly COSMOVISOR_ARTIFACT="cosmovisor-v1.7.3-linux-amd64.tar.gz"
readonly COSMOVISOR_ARTIFACT_SHA256="3df6ef38cf976b00d226f391dc6866b8dc4040fc2f1b4a780d248f6e1cc9332e"
readonly COSMOVISOR_RELEASE_BASE="https://github.com/cosmos/cosmos-sdk/releases/download/cosmovisor/${COSMOVISOR_VERSION}"
readonly GO_VERSION="1.26.8"
readonly GO_LINUX_AMD64_SHA256="d0f743b33e8d8945e6b1f432edd15785c70507121d6e2a723b21285eddf8b57b"
readonly GO_ROOT="$HOME/.local/go-${GO_VERSION}"
# Keep the process manager private to Limonata. A global Cosmovisor binary may
# be used by other Cosmos validators on this host and must never be overwritten.
readonly COSMOVISOR_BIN="$HOME/.local/libexec/valley-of-limonata/cosmovisor"
readonly LIMONATA_BIN_DIR="$HOME/go/bin"
readonly LIMONATA_BIN="$LIMONATA_BIN_DIR/limonatad"

export PATH="$LIMONATA_BIN_DIR:$PATH"

# v0.3.6 contains the historical Limonata upgrade handlers and is explicitly
# designed to replay pre-v0.3.6 history byte-for-byte. Pre-stage the same pinned
# binary in these historical Cosmovisor slots so a fresh genesis sync can traverse
# old on-chain upgrade boundaries without downloading or executing mutable binaries.
readonly HISTORICAL_UPGRADES=(
    "valgrant-v1"
    "encmempool-threshold-vpcap-v1"
    "gassponsor-security-caps-v1"
    "encmempool-transparent-dkg-v1"
    "encmempool-dkg-dealing-retention-v1"
    "encmempool-strict-concentration-v1"
)

# ==== CONFIG ====
echo -e "\n--- Limonata Testnet Node Setup ---"

LOGO="
 __
/__ ._ _. ._   _|   \\  / _. | |  _
\_| | (_| | | (_|    \\/ (_| | | (/_ \\/
                                    /
"

echo "$LOGO"
echo "Pinned release: ${LIMONATA_RELEASE} (${LIMONATA_RELEASE_COMMIT})"
echo "Fresh installs use this replay-compatible release from block 1 under Cosmovisor."
echo "User-facing binary path: ${LIMONATA_BIN}"

prompt_short_yes_no() {
    local prompt=$1 default_value=$2 answer
    while true; do
        read -r -p "$prompt" answer
        answer=${answer:-$default_value}
        case "${answer,,}" in
            y|n) printf '%s' "${answer,,}"; return ;;
            *) echo "Please enter y or n." >&2 ;;
        esac
    done
}

while [ -z "${LIMONATA_MONIKER:-}" ]; do
    read -r -p "Enter your LIMONATA_MONIKER: " LIMONATA_MONIKER
    [ -z "$LIMONATA_MONIKER" ] && echo "Moniker cannot be empty."
done

while true; do
    read -r -p "Enter a two-digit port prefix from 10 to 64 (default: 26): " LIMONATA_PORT
    LIMONATA_PORT=${LIMONATA_PORT:-26}
    if [[ "$LIMONATA_PORT" =~ ^([1-5][0-9]|6[0-4])$ ]]; then
        break
    fi
    echo "Invalid port prefix. Enter exactly two digits from 10 to 64."
done

echo
echo "Indexer setting:"
echo "- ON  = keeps the transaction indexer enabled, useful for search/query tooling."
echo "- OFF = disables transaction indexing, lighter on disk/IO but tx search will be limited."
LIMONATA_INDEXER_ENABLED=$(prompt_short_yes_no "Enable transaction indexer? (y/n, default y): " y)

echo
echo "Pruning setting:"
echo "- custom pruning keeps recent state only, reducing disk usage for normal validators."
echo "- pruning-keep-recent = 100 means keep the latest 100 recent states."
echo "- pruning-interval = 19 means prune every 19 blocks."
LIMONATA_CUSTOM_PRUNING=$(prompt_short_yes_no "Use custom pruning (keep-recent=100, interval=19)? (y/n, default y): " y)
LIMONATA_STATE_SYNC=$(prompt_short_yes_no "Enable official state sync for a faster initial sync? (y/n, default y): " y)

while true; do
    read -r -p "Install method - verified prebuilt binary or build pinned source? (p/s, default p): " INSTALL_METHOD
    INSTALL_METHOD=${INSTALL_METHOD:-p}
    [[ "${INSTALL_METHOD,,}" =~ ^(p|s)$ ]] && break
    echo "Please enter p for prebuilt or s for source."
done

SETUP_UFW=$(prompt_short_yes_no "Configure UFW firewall rules for Limonata? (y/n, default n): " n)
if [ "$SETUP_UFW" = "y" ]; then
    while true; do
        read -r -p "Enter the current SSH port that must remain reachable (default: 22): " SSH_PORT
        SSH_PORT=${SSH_PORT:-22}
        if [[ "$SSH_PORT" =~ ^[0-9]+$ ]] && [ "$SSH_PORT" -ge 1 ] && [ "$SSH_PORT" -le 65535 ]; then
            break
        fi
        echo "Invalid SSH port. Enter a number from 1 to 65535."
    done
fi

if [ -z "${LIMONATA_SERVICE_NAME:-}" ]; then
    while true; do
        read -r -p "Enter service name (default 'limonatad'): " LIMONATA_SERVICE_NAME
        LIMONATA_SERVICE_NAME=${LIMONATA_SERVICE_NAME:-limonatad}
        [[ "$LIMONATA_SERVICE_NAME" =~ ^[A-Za-z0-9_.@-]+$ ]] && break
        echo "Invalid service name. Use letters, numbers, dots, underscores, @, or hyphens only."
        LIMONATA_SERVICE_NAME=""
    done
fi
if ! [[ "$LIMONATA_SERVICE_NAME" =~ ^[A-Za-z0-9_.@-]+$ ]]; then
    echo "Invalid service name. Use letters, numbers, dots, underscores, @, or hyphens only."
    exit 1
fi

echo "Using Service Name: ${LIMONATA_SERVICE_NAME}"

# Fresh installation only. Neither an operator prompt nor an environment variable
# may authorize replacing node data or an existing validator signing watermark.
guard_fresh_limonata_install() {
    local unit="$LIMONATA_SERVICE_NAME.service"
    local target load_state

    for target in \
        "$HOME/.limonatad" \
        "$LIMONATA_BIN" \
        "/usr/local/bin/limonatad" \
        "/etc/systemd/system/$unit" \
        "/run/systemd/system/$unit" \
        "/lib/systemd/system/$unit" \
        "/usr/lib/systemd/system/$unit" \
        "/etc/systemd/system/multi-user.target.wants/$unit"; do
        if [ -e "$target" ] || [ -L "$target" ]; then
            echo "REFUSED: existing node, binary, or unit path detected: $target" >&2
            echo "This installer supports fresh installations only; use a separately reviewed recovery procedure." >&2
            return 1
        fi
    done

    if command -v limonatad >/dev/null 2>&1; then
        echo "REFUSED: existing limonatad executable found in PATH." >&2
        return 1
    fi

    if ! command -v systemctl >/dev/null 2>&1; then
        echo "REFUSED: cannot inspect systemd unit state." >&2
        return 1
    fi
    if ! load_state=$(systemctl show --no-pager --property=LoadState --value "$unit" 2>/dev/null); then
        echo "REFUSED: systemd unit state could not be verified." >&2
        return 1
    fi
    if [ "$load_state" != "not-found" ]; then
        echo "REFUSED: systemd unit state is not fresh: $load_state" >&2
        return 1
    fi
}

if ! guard_fresh_limonata_install; then
    exit 1
fi

# Only bootstrap the tools needed for genesis verification if missing. Do not
# install the remaining packages or modify the operator's profile on a rejected
# genesis, including the former testnet URL now serving mainnet.
if ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
    sudo apt update -y
    sudo apt install -y curl jq ca-certificates
fi

WORKDIR=$(mktemp -d)
cleanup() {
    rm -rf "$WORKDIR"
}
trap cleanup EXIT

# Verify the canonical testnet genesis before installing executables or
# initializing a node home. The upstream URL is mutable and may point to a
# different network; a late failure would strand a partially installed node.
verify_genesis_candidate() {
    local candidate=$1 actual_sha chain_id
    if ! actual_sha=$(sha256sum "$candidate" | awk '{print $1}'); then
        echo "Could not hash genesis candidate. Refusing installation." >&2
        return 1
    fi
    if [ "$actual_sha" != "$LIMONATA_GENESIS_SHA256" ]; then
        echo "Pinned genesis SHA256 mismatch. Refusing installation." >&2
        echo "Expected: $LIMONATA_GENESIS_SHA256" >&2
        echo "Observed: $actual_sha" >&2
        echo "The upstream URL may now serve another network; obtain a reviewed testnet source before retrying." >&2
        return 1
    fi
    if ! chain_id=$(jq -r '.chain_id // empty' "$candidate"); then
        echo "Malformed genesis JSON. Refusing installation." >&2
        return 1
    fi
    if [ "$chain_id" != "limonata_10777-1" ]; then
        echo "Genesis chain-id mismatch. Refusing installation." >&2
        echo "Observed: ${chain_id:-<missing>}" >&2
        return 1
    fi
}

GENESIS_CANDIDATE="$WORKDIR/limonata-genesis.json"
if ! curl -fsSL "$LIMONATA_GENESIS_URL" -o "$GENESIS_CANDIDATE"; then
    echo "Genesis download failed. Refusing installation." >&2
    exit 1
fi
if ! verify_genesis_candidate "$GENESIS_CANDIDATE"; then
    exit 1
fi

sudo apt update -y
sudo apt install -y curl git jq bc build-essential gcc unzip wget lz4 openssl gnupg ca-certificates
mkdir -p "$LIMONATA_BIN_DIR"
if ! grep -Fqx 'export PATH="$HOME/go/bin:$PATH"' "$HOME/.bash_profile" 2>/dev/null; then
    echo 'export PATH="$HOME/go/bin:$PATH"' >> "$HOME/.bash_profile"
fi

install_go_toolchain() {
    local archive="$WORKDIR/go${GO_VERSION}.linux-amd64.tar.gz"

    if [ -x "$GO_ROOT/bin/go" ] && "$GO_ROOT/bin/go" version | grep -q "go${GO_VERSION}"; then
        echo "Pinned Go toolchain already installed: $GO_ROOT"
        return
    fi

    echo "Installing pinned Go ${GO_VERSION} toolchain..."
    curl -fsSL "https://go.dev/dl/go${GO_VERSION}.linux-amd64.tar.gz" -o "$archive"
    echo "${GO_LINUX_AMD64_SHA256}  ${archive}" | sha256sum -c -
    rm -rf "$GO_ROOT"
    mkdir -p "$GO_ROOT"
    tar -xzf "$archive" -C "$GO_ROOT" --strip-components=1
    "$GO_ROOT/bin/go" version
}

install_cosmovisor() {
    local archive="$WORKDIR/${COSMOVISOR_ARTIFACT}"
    local extract_dir="$WORKDIR/cosmovisor-release"
    local binary_dir staged_private

    echo "Installing pinned Cosmovisor ${COSMOVISOR_VERSION} from the verified release artifact..."
    curl -fsSL "${COSMOVISOR_RELEASE_BASE}/${COSMOVISOR_ARTIFACT}" -o "$archive"
    echo "${COSMOVISOR_ARTIFACT_SHA256}  ${archive}" | sha256sum -c -
    mkdir -p "$extract_dir"
    tar -xzf "$archive" -C "$extract_dir"
    if [ ! -f "$extract_dir/cosmovisor" ]; then
        echo "Verified Cosmovisor archive does not contain the expected binary."
        exit 1
    fi
    binary_dir=$(dirname -- "$COSMOVISOR_BIN")
    mkdir -p "$binary_dir"
    if [ -L "$COSMOVISOR_BIN" ]; then
        echo "Refusing an existing Cosmovisor symlink in the Limonata-private path."
        exit 1
    fi
    if [ -e "$COSMOVISOR_BIN" ]; then
        if [ ! -f "$COSMOVISOR_BIN" ] || [ ! -x "$COSMOVISOR_BIN" ] ||
           ! cmp -s "$extract_dir/cosmovisor" "$COSMOVISOR_BIN"; then
            echo "Refusing to overwrite an unknown Limonata-private Cosmovisor binary."
            exit 1
        fi
        echo "Reusing byte-identical pinned Cosmovisor from the Limonata-private path."
    else
        # Link an already-staged executable exclusively: ln -T fails if another
        # process created the destination, rather than replacing its bytes.
        staged_private=$(mktemp "$binary_dir/.cosmovisor.XXXXXXXX")
        if ! install -m 0755 "$extract_dir/cosmovisor" "$staged_private" ||
           ! ln -T "$staged_private" "$COSMOVISOR_BIN"; then
            rm -f -- "$staged_private"
            echo "Refusing to replace a concurrently created Cosmovisor path."
            exit 1
        fi
        rm -f -- "$staged_private"
    fi
    "$COSMOVISOR_BIN" --help >/dev/null
}

install_cosmovisor

STAGED_BINARY="$WORKDIR/limonatad"

install_verified_prebuilt() {
    local release_dir="$WORKDIR/release"
    local gnupg_home="$release_dir/gnupg"
    local key_fingerprint actual_sha

    mkdir -p "$release_dir" "$gnupg_home"
    chmod 700 "$gnupg_home"

    echo "Downloading pinned official Limonata ${LIMONATA_RELEASE} release..."
    curl -fsSL "${LIMONATA_RELEASE_BASE}/${LIMONATA_ARTIFACT}" -o "$release_dir/${LIMONATA_ARTIFACT}"
    curl -fsSL "${LIMONATA_RELEASE_BASE}/SHA256SUMS.txt" -o "$release_dir/SHA256SUMS.txt"
    curl -fsSL "${LIMONATA_RELEASE_BASE}/SHA256SUMS.txt.asc" -o "$release_dir/SHA256SUMS.txt.asc"
    curl -fsSL "${LIMONATA_RELEASE_BASE}/limonata-release-signing-key.asc" -o "$release_dir/limonata-release-signing-key.asc"

    key_fingerprint=$(gpg --batch --homedir "$gnupg_home" --with-colons --import-options show-only --import \
        "$release_dir/limonata-release-signing-key.asc" 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')
    if [ "$key_fingerprint" != "$LIMONATA_SIGNING_KEY_FINGERPRINT" ]; then
        echo "Release signing key fingerprint mismatch. Refusing installation."
        echo "Expected: $LIMONATA_SIGNING_KEY_FINGERPRINT"
        echo "Observed: ${key_fingerprint:-<none>}"
        exit 1
    fi

    gpg --batch --homedir "$gnupg_home" --import "$release_dir/limonata-release-signing-key.asc" >/dev/null 2>&1
    gpg --batch --homedir "$gnupg_home" --verify "$release_dir/SHA256SUMS.txt.asc" "$release_dir/SHA256SUMS.txt"

    actual_sha=$(sha256sum "$release_dir/${LIMONATA_ARTIFACT}" | awk '{print $1}')
    if [ "$actual_sha" != "$LIMONATA_ARTIFACT_SHA256" ]; then
        echo "Pinned artifact SHA256 mismatch. Refusing installation."
        echo "Expected: $LIMONATA_ARTIFACT_SHA256"
        echo "Observed: $actual_sha"
        exit 1
    fi

    (
        cd "$release_dir"
        grep "  ${LIMONATA_ARTIFACT}$" SHA256SUMS.txt | sha256sum -c -
        tar -xzf "$LIMONATA_ARTIFACT"
    )

    if [ ! -x "$release_dir/limonatad" ]; then
        echo "Verified archive does not contain an executable limonatad binary."
        exit 1
    fi
    install -m 0755 "$release_dir/limonatad" "$STAGED_BINARY"
}

build_pinned_source() {
    local source_dir="$WORKDIR/limonata-src"
    local actual_commit

    echo "Building Limonata ${LIMONATA_RELEASE} from pinned source commit..."
    git clone --depth 1 --branch "$LIMONATA_RELEASE" "$LIMONATA_REPO" "$source_dir"
    actual_commit=$(git -C "$source_dir" rev-parse HEAD)
    if [ "$actual_commit" != "$LIMONATA_RELEASE_COMMIT" ]; then
        echo "Source tag resolved to an unexpected commit. Refusing build."
        echo "Expected: $LIMONATA_RELEASE_COMMIT"
        echo "Observed: $actual_commit"
        exit 1
    fi

    local build_bin_dir="$WORKDIR/source-bin"
    local built_binary="$build_bin_dir/evmd"
    mkdir -p "$build_bin_dir"
    PATH="$GO_ROOT/bin:$PATH" GOBIN="$build_bin_dir" CGO_ENABLED=1 make -C "$source_dir" install
    if [ ! -x "$built_binary" ]; then
        echo "Source build did not produce the upstream evmd binary at $built_binary"
        exit 1
    fi
    install -m 0755 "$built_binary" "$STAGED_BINARY"
}

if [[ "$INSTALL_METHOD" =~ ^[Ss]$ ]]; then
    install_go_toolchain
    build_pinned_source
else
    install_verified_prebuilt
fi

VERSION_OUTPUT=$("$STAGED_BINARY" version --long 2>/dev/null || "$STAGED_BINARY" version 2>/dev/null || true)
echo "$VERSION_OUTPUT"
if ! grep -Eq '(^|[^0-9])v?0\.3\.6([^0-9]|$)' <<<"$VERSION_OUTPUT"; then
    echo "Staged binary does not report v0.3.6. Refusing installation."
    exit 1
fi

# Put the operator-facing binary in ~/go/bin, matching the Valley of Story UX.
# After Cosmovisor initialization this path becomes a symlink to current/bin.
# Recheck after downloads/builds, before creating the operator binary.
if ! guard_fresh_limonata_install; then
    exit 1
fi
install -m 0755 "$STAGED_BINARY" "$LIMONATA_BIN"

{
    printf 'export LIMONATA_MONIKER=%q\n' "$LIMONATA_MONIKER"
    echo "export LIMONATA_CHAIN_ID=\"limonata_10777-1\""
    echo "export LIMONATA_EVM_CHAIN_ID=\"10777\""
    echo "export LIMONATA_PORT=\"$LIMONATA_PORT\""
    echo "export LIMONATA_HOME=\"$HOME/.limonatad\""
    echo "export LIMONATA_EVM_RPC=\"https://rpc.limonata.xyz\""
    echo "export LIMONATA_STAKING_GAS_PRICE=\"1000000000aLIMO\""
    echo "export LIMONATA_TARGET_VERSION=\"${LIMONATA_RELEASE}\""
} >> "$HOME/.bash_profile"
# shellcheck disable=SC1091
source "$HOME/.bash_profile"
LIMONATA_HOME=${LIMONATA_HOME:-$HOME/.limonatad}

if [[ "$SETUP_UFW" =~ ^[Yy]$ ]]; then
    sudo apt install -y ufw
    sudo ufw allow "${SSH_PORT}/tcp" comment "SSH Access"
    sudo ufw allow "${LIMONATA_PORT}656/tcp" comment "Limonata Testnet P2P"
    sudo ufw --force enable
    sudo ufw status verbose
fi

# The candidate was authenticated before any executable or node home existed.
# Initialize with the pinned binary, then install only those reviewed bytes.
"$LIMONATA_BIN" --home "$LIMONATA_HOME" init "$LIMONATA_MONIKER" --chain-id limonata_10777-1
install -m 0644 "$GENESIS_CANDIDATE" "$LIMONATA_HOME/config/genesis.json"
"$LIMONATA_BIN" --home "$LIMONATA_HOME" genesis validate-genesis

CFG="$LIMONATA_HOME/config/config.toml"
APP="$LIMONATA_HOME/config/app.toml"
sed -i 's#^persistent_peers =.*#persistent_peers = "4b154368aab24cb5b31c927efd50c73d0f4f9799@142.127.103.79:26656"#' "$CFG"
sed -i 's/^type = "flood"/type = "app"/' "$CFG"
sed -i 's/^minimum-gas-prices = .*/minimum-gas-prices = "0aLIMO"/' "$APP"

if [[ "$LIMONATA_INDEXER_ENABLED" =~ ^[Nn]$ ]]; then
    sed -i 's/^indexer = .*/indexer = "null"/' "$CFG"
else
    sed -i 's/^indexer = .*/indexer = "kv"/' "$CFG"
fi

if [[ "$LIMONATA_CUSTOM_PRUNING" =~ ^[Yy]$ ]]; then
    sed -i 's/^pruning = .*/pruning = "custom"/' "$APP"
    sed -i 's/^pruning-keep-recent = .*/pruning-keep-recent = "100"/' "$APP"
    sed -i 's/^pruning-interval = .*/pruning-interval = "19"/' "$APP"
fi

sed -i.bak -e "s%laddr = \"tcp://0.0.0.0:26656\"%laddr = \"tcp://0.0.0.0:${LIMONATA_PORT}656\"%;
s%prometheus_listen_addr = \":26660\"%prometheus_listen_addr = \":${LIMONATA_PORT}660\"%;
s%proxy_app = \"tcp://127.0.0.1:26658\"%proxy_app = \"tcp://127.0.0.1:${LIMONATA_PORT}658\"%;
s%laddr = \"tcp://127.0.0.1:26657\"%laddr = \"tcp://127.0.0.1:${LIMONATA_PORT}657\"%" "$CFG"

sed -i.bak -e "s%address = \"tcp://localhost:1317\"%address = \"tcp://localhost:${LIMONATA_PORT}317\"%;
s%address = \"localhost:9090\"%address = \"localhost:${LIMONATA_PORT}090\"%;
s%address = \"127.0.0.1:8545\"%address = \"127.0.0.1:${LIMONATA_PORT}545\"%;
s%ws-address = \"127.0.0.1:8546\"%ws-address = \"127.0.0.1:${LIMONATA_PORT}546\"%" "$APP"

normalize_state_sync_rpc() {
    local rpc=${1:-}
    printf '%s' "${rpc%/}"
}

state_sync_now_epoch() {
    date -u +%s
}

fetch_state_sync_rpc_height() {
    local rpc=$1 payload network height block_time block_epoch now_epoch catching_up
    # Local operator-readiness policy, not a protocol/unbonding-time guarantee.
    local max_age_seconds=600 max_future_skew_seconds=60

    payload=$(curl -fsS --max-time 15 "$rpc/status") || return 1
    network=$(jq -r '.result.node_info.network // empty' <<<"$payload")
    height=$(jq -r '.result.sync_info.latest_block_height // empty' <<<"$payload")
    block_time=$(jq -r '.result.sync_info.latest_block_time // empty' <<<"$payload")
    catching_up=$(jq -r '.result.sync_info.catching_up' <<<"$payload")

    [ "$network" = "limonata_10777-1" ] || return 1
    [[ "$height" =~ ^[1-9][0-9]{0,15}$ ]] || return 1
    if [ "${#height}" -eq 16 ] && [ "$height" -gt 9007199254740991 ]; then
        return 1
    fi
    [ "$height" -gt 2000 ] || return 1
    [ "$catching_up" = "false" ] || return 1
    [[ "$block_time" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?(Z|[+-][0-9]{2}:[0-9]{2})$ ]] || return 1
    block_epoch=$(date -u -d "$block_time" +%s 2>/dev/null) || return 1
    now_epoch=$(state_sync_now_epoch) || return 1
    [[ "$block_epoch" =~ ^[1-9][0-9]*$ && "$now_epoch" =~ ^[1-9][0-9]*$ ]] || return 1
    [ "$block_epoch" -le "$((now_epoch + max_future_skew_seconds))" ] || return 1
    [ "$((now_epoch - block_epoch))" -le "$max_age_seconds" ] || return 1

    printf '%s' "$height"
}

fetch_state_sync_commit_hash() {
    local rpc=$1 trust=$2 payload network returned_height hash

    payload=$(curl -fsS --max-time 15 "$rpc/commit?height=$trust") || return 1
    network=$(jq -r '.result.signed_header.header.chain_id // empty' <<<"$payload")
    returned_height=$(jq -r '.result.signed_header.header.height // empty' <<<"$payload")
    hash=$(jq -r '.result.signed_header.commit.block_id.hash // empty' <<<"$payload")

    [ "$network" = "limonata_10777-1" ] || return 1
    [ "$returned_height" = "$trust" ] || return 1
    [[ "$hash" =~ ^[0-9A-Fa-f]{64}$ ]] || return 1

    printf '%s' "${hash^^}"
}

configure_state_sync() {
    local primary_rpc witness_rpc primary_latest witness_latest latest trust
    local primary_hash witness_hash

    primary_rpc=$(normalize_state_sync_rpc "${LIMONATA_STATE_SYNC_PRIMARY_RPC:-https://rpc-limonata.posthuman.digital}")
    witness_rpc=$(normalize_state_sync_rpc "${LIMONATA_STATE_SYNC_WITNESS_RPC:-https://limonata.rpc.t.anode.team}")

    if [ -z "$primary_rpc" ] || [ -z "$witness_rpc" ] || [ "$primary_rpc" = "$witness_rpc" ]; then
        echo "State sync requires two distinct CometBFT RPC endpoints for independent verification." >&2
        return 1
    fi

    if ! primary_latest=$(fetch_state_sync_rpc_height "$primary_rpc"); then
        echo "Primary state-sync RPC is unavailable, stale, malformed, catching up, or on the wrong chain." >&2
        return 1
    fi
    if ! witness_latest=$(fetch_state_sync_rpc_height "$witness_rpc"); then
        echo "Witness state-sync RPC is unavailable, stale, malformed, catching up, or on the wrong chain." >&2
        return 1
    fi

    if [ "$primary_latest" -lt "$witness_latest" ]; then
        latest=$primary_latest
    else
        latest=$witness_latest
    fi
    trust=$(( (latest - 2000) / 1000 * 1000 ))
    [ "$trust" -gt 0 ] || return 1

    if ! primary_hash=$(fetch_state_sync_commit_hash "$primary_rpc" "$trust"); then
        echo "Primary state-sync RPC did not return a valid trusted commit." >&2
        return 1
    fi
    if ! witness_hash=$(fetch_state_sync_commit_hash "$witness_rpc" "$trust"); then
        echo "Witness state-sync RPC did not return a valid trusted commit." >&2
        return 1
    fi
    if [ "$primary_hash" != "$witness_hash" ]; then
        echo "State-sync RPCs disagree at trusted height $trust. Refusing state sync." >&2
        return 1
    fi

    grep -q '^\[statesync\]' "$CFG" || return 1
    sed -i "/^\[statesync\]/,/^\[/ { \
      s/^enable *=.*/enable = true/; \
      s#^rpc_servers *=.*#rpc_servers = \"$primary_rpc,$witness_rpc\"#; \
      s/^trust_height *=.*/trust_height = $trust/; \
      s/^trust_hash *=.*/trust_hash = \"$primary_hash\"/; \
      s/^trust_period *=.*/trust_period = \"168h0m0s\"/ }" "$CFG"

    echo "State sync configured: trusted height $trust matched across two CometBFT RPC endpoints."
}

if [ "$LIMONATA_STATE_SYNC" = "y" ]; then
    if ! configure_state_sync; then
        echo "WARNING: State sync configuration failed because two CometBFT RPC endpoints could not independently agree on valid trust data."
        CONTINUE_GENESIS=$(prompt_short_yes_no "Continue with normal genesis sync instead? (y/n, default n): " n)
        if [ "$CONTINUE_GENESIS" != "y" ]; then
            echo "Installation stopped before the service was created. Re-run when the state-sync RPC is available, or choose normal genesis sync."
            exit 1
        fi
    fi
fi

# Initialize Cosmovisor with v0.3.6 as the genesis binary. The same replay-safe
# binary is pre-staged under known historical upgrade names so Cosmovisor does not
# need auto-download while a fresh node traverses old upgrade heights.
export DAEMON_NAME=limonatad
export DAEMON_HOME="$LIMONATA_HOME"
export DAEMON_DATA_BACKUP_DIR="$LIMONATA_HOME/cosmovisor/backup"
mkdir -p "$DAEMON_DATA_BACKUP_DIR"
"$COSMOVISOR_BIN" init "$LIMONATA_BIN"
mkdir -p "$LIMONATA_HOME/cosmovisor/upgrades"

for upgrade_name in "${HISTORICAL_UPGRADES[@]}"; do
    upgrade_bin_dir="$LIMONATA_HOME/cosmovisor/upgrades/${upgrade_name}/bin"
    mkdir -p "$upgrade_bin_dir"
    install -m 0755 "$LIMONATA_HOME/cosmovisor/genesis/bin/limonatad" "$upgrade_bin_dir/limonatad"
done

rm -f "$LIMONATA_BIN"
ln -s "$LIMONATA_HOME/cosmovisor/current/bin/limonatad" "$LIMONATA_BIN"

if [ ! -x "$(readlink -f "$LIMONATA_BIN")" ]; then
    echo "Cosmovisor current binary symlink is invalid. Refusing to create the service."
    exit 1
fi

sudo tee "/etc/systemd/system/${LIMONATA_SERVICE_NAME}.service" > /dev/null <<EOF
[Unit]
Description=Cosmovisor Limonata Testnet Node (${LIMONATA_SERVICE_NAME})
After=network-online.target
Wants=network-online.target

[Service]
User=$USER
Type=simple
WorkingDirectory=$LIMONATA_HOME
ExecStart=$COSMOVISOR_BIN run start --home $LIMONATA_HOME --chain-id limonata_10777-1 --evm.evm-chain-id 10777 --minimum-gas-prices 0aLIMO
StandardOutput=journal
StandardError=journal
Restart=on-failure
RestartSec=5
LimitNOFILE=65536
LimitNPROC=65536
Environment="DAEMON_NAME=limonatad"
Environment="DAEMON_HOME=$LIMONATA_HOME"
Environment="DAEMON_ALLOW_DOWNLOAD_BINARIES=false"
Environment="DAEMON_DOWNLOAD_MUST_HAVE_CHECKSUM=true"
Environment="DAEMON_RESTART_AFTER_UPGRADE=true"
Environment="DAEMON_DATA_BACKUP_DIR=$LIMONATA_HOME/cosmovisor/backup"
Environment="UNSAFE_SKIP_BACKUP=true"

[Install]
WantedBy=multi-user.target
EOF

echo "export LIMONATA_SERVICE_NAME=\"${LIMONATA_SERVICE_NAME}\"" >> "$HOME/.bash_profile"

sudo systemctl daemon-reload
sudo systemctl enable "$LIMONATA_SERVICE_NAME"
sudo systemctl restart "$LIMONATA_SERVICE_NAME"

if systemctl is-active --quiet "$LIMONATA_SERVICE_NAME"; then
    echo "Node installation and Cosmovisor service started successfully!"
    echo "CLI binary: $LIMONATA_BIN"
    echo "Current binary: $(readlink -f "$LIMONATA_BIN")"
    "$LIMONATA_BIN" --home "$LIMONATA_HOME" version || true
    echo "Monitor sync status with: curl -s http://127.0.0.1:${LIMONATA_PORT}657/status | jq '.result.sync_info'"
else
    echo "Node installation failed. Please check the logs for more information."
    echo "sudo journalctl -u ${LIMONATA_SERVICE_NAME} -fn 100"
    exit 1
fi

echo "sudo journalctl -u ${LIMONATA_SERVICE_NAME} -fn 100"
echo "Let's Buidl Limonata Together"

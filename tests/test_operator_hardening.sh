#!/bin/bash

set -euo pipefail

wrapper="resources/valleyofLimonata.sh"
installer="resources/limonata_node_install_testnet.sh"
updater="resources/limonata_update.sh"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

[ -f "$wrapper" ] || fail "wrapper missing"
[ -f "$installer" ] || fail "installer missing"
[ -f "$updater" ] || fail "updater missing"

# The startup screen and option 4 share ENDPOINTS. Never advertise the former
# genesis source as a usable testnet URL or unvalidated RPCs as ready.
endpoint_text=$(sed -n '/^ENDPOINTS="/,/^"$/p' "$wrapper")
for required in \
    'Testnet genesis: ${YELLOW}UNKNOWN (no verified download source)' \
    'serves mainnet; do not use for testnet bootstrap' \
    'State-sync primary RPC candidate (unverified):' \
    'State-sync witness RPC candidate (unverified):' \
    'State-sync readiness: UNKNOWN; requires verified testnet genesis and independent RPC quorum.'; do
    grep -Fq "$required" <<< "$endpoint_text" || fail "endpoint guidance missing: $required"
done
if grep -Eq '^- (Genesis|State-sync primary RPC|State-sync witness RPC):' <<< "$endpoint_text"; then
    fail "unqualified bootstrap endpoint in operator guidance"
fi

installer_sha=$(sha256sum "$installer" | awk '{print $1}')
updater_sha=$(sha256sum "$updater" | awk '{print $1}')
grep -Fq "readonly VALLEY_INSTALLER_SHA256=\"${installer_sha}\"" "$wrapper" || fail "wrapper installer SHA pin mismatch"
grep -Fq "readonly VALLEY_UPDATER_SHA256=\"${updater_sha}\"" "$wrapper" || fail "wrapper updater SHA pin mismatch"
grep -Fq 'sha256sum "$child_path"' "$wrapper" || fail "wrapper does not hash child scripts before execution"
grep -Fq 'Valley child script integrity check failed. Refusing execution.' "$wrapper" || fail "wrapper lacks fail-closed child integrity guard"
grep -Fq 'readonly VALLEY_SCRIPT_COMMIT="0d837643ef603ae51e2dfa3ffc25044470d97ff3"' "$wrapper" || fail "wrapper child commit is not immutable"
grep -Fq 'curl -fsSL "${VALLEY_SCRIPT_BASE}/${script_name}"' "$wrapper" || fail "remote child download is not fail-closed"

if grep -RIEq 'raw\.githubusercontent\.com/.*/main|/releases/latest/' README.md docs resources; then
    fail "mutable main/latest executable or documentation URL remains"
fi
if grep -R -Fq '/COMMIT/' README.md docs/usage.md; then
    fail "documentation contains an unresolved wrapper commit placeholder"
fi

# The reviewed wrapper link must agree across both guides, and its documented
# digest must track the checked-out wrapper. Byte-compare the immutable URL
# against this file when repinning; the offline check needs no network access.
wrapper_url_pattern='https://raw\.githubusercontent\.com/hubofvalley/Valley-of-Limonata-Testnet/[0-9a-f]{40}/resources/valleyofLimonata\.sh'
readme_url=$(grep -Eo "$wrapper_url_pattern" README.md) || fail "README wrapper URL is not immutable"
usage_url=$(grep -Eo "$wrapper_url_pattern" docs/usage.md) || fail "usage wrapper URL is not immutable"
[ "$readme_url" = "$usage_url" ] || fail "reviewed wrapper URLs disagree"
wrapper_sha=$(sha256sum "$wrapper" | awk '{print $1}')
for guide in README.md docs/usage.md; do
    grep -Fxq "Reviewed wrapper SHA-256: \`${wrapper_sha}\`." "$guide" || fail "$guide reviewed wrapper digest mismatch"
done

grep -Fq 'readonly LIMONATA_RELEASE="limonata-v0.3.6"' "$updater" || fail "legacy updater release is not pinned"
grep -Fq 'readonly LIMONATA_ARTIFACT_SHA256="39ff376963498de120604c273d50751afc005ebeec9cbcca88c0f732eff56125"' "$updater" || fail "legacy updater artifact SHA is not pinned"
grep -Fq 'readonly LIMONATA_SIGNING_KEY_FINGERPRINT="A45380198F390AF69126AE12E4ECEC477C1735FB"' "$updater" || fail "legacy updater signing fingerprint is not pinned"
grep -Fq 'SHA256SUMS.txt.asc' "$updater" || fail "legacy updater does not download signed checksum"
grep -Fq 'gpg --batch --homedir "$GNUPG_HOME" --verify' "$updater" || fail "legacy updater does not verify checksum signature"
grep -Fq 'Pinned artifact SHA256 mismatch. Refusing update.' "$updater" || fail "legacy updater lacks pinned artifact fail-closed check"
grep -Fq 'This installer supports Linux x86_64 (AMD64) only.' "$installer" || fail "installer lacks architecture preflight"
grep -Fq 'GOBIN="$build_bin_dir"' "$installer" || fail "source build does not isolate its output"
grep -Fq 'built_binary="$build_bin_dir/evmd"' "$installer" || fail "source build does not stage upstream evmd output"
grep -Fq "printf 'export LIMONATA_MONIKER=%q\\n'" "$installer" || fail "moniker is not shell-safe when persisted"

tmp=$(mktemp -d)
cleanup() {
    rm -rf "$tmp"
}
trap cleanup EXIT

# Execute only the documented launch block with mocked curl and bash. The real
# SHA-256 check runs against the fixture; the wrapper itself never executes.
mkdir -p "$tmp/launch-bin"
cat > "$tmp/launch-bin/curl" <<'EOF'
#!/bin/bash
set -eu
[[ $# == 4 && $1 == -fsSL && $2 == "$FIXTURE_URL" && $3 == -o ]] || exit 90
case "$FIXTURE_MODE" in
    valid) cp "$FIXTURE_WRAPPER" "$4" ;;
    corrupt) printf 'corrupt\n' > "$4" ;;
    partial) printf 'partial\n' > "$4"; exit 22 ;;
    failed) exit 22 ;;
    complete_failed) cp "$FIXTURE_WRAPPER" "$4"; exit 22 ;;
    *) exit 91 ;;
esac
EOF
cat > "$tmp/launch-bin/bash" <<'EOF'
#!/bin/bash
set -eu
printf 'executed\n' >> "$FIXTURE_MARKER"
[[ $# == 1 && -f $1 ]] || exit 92
cmp -s "$FIXTURE_WRAPPER" "$1" || exit 93
EOF
chmod +x "$tmp/launch-bin/curl" "$tmp/launch-bin/bash"
for guide in README.md docs/usage.md; do
    awk '/^```bash$/ && !started {started=1; next}
         started && /^```$/ {exit}
         started {print}' "$guide" > "$tmp/launch.sh"
    /bin/bash -n "$tmp/launch.sh" || fail "$guide launch syntax"
    for mode in valid corrupt partial failed complete_failed; do
        rm -f "$tmp/launch-marker"
        mkdir -p "$tmp/launch-tmp"
        if FIXTURE_MODE="$mode" FIXTURE_URL="$readme_url" FIXTURE_WRAPPER="$PWD/$wrapper" \
            FIXTURE_MARKER="$tmp/launch-marker" TMPDIR="$tmp/launch-tmp" \
            PATH="$tmp/launch-bin:$PATH" /bin/bash "$tmp/launch.sh" > "$tmp/launch.out" 2>&1; then
            [ "$mode" = valid ] || fail "$guide accepted $mode download"
            [ "$(cat "$tmp/launch-marker")" = executed ] || fail "$guide did not execute verified wrapper"
        else
            [ "$mode" != valid ] || fail "$guide rejected valid wrapper"
            [ ! -e "$tmp/launch-marker" ] || fail "$guide executed an invalid wrapper"
        fi
        [ -z "$(ls -A "$tmp/launch-tmp")" ] || fail "$guide leaked temporary download"
    done
done

# Environment/profile service names must be rejected before the interactive menu
# can reach node/service operations.
mkdir -p "$tmp/home"
: > "$tmp/home/.bash_profile"
set +e
printf '\n' | HOME="$tmp/home" LIMONATA_SERVICE_NAME='bad/name' bash "$wrapper" >"$tmp/wrapper-env.out" 2>&1
status=$?
set -e
[ "$status" -ne 0 ] || fail "wrapper accepted invalid service name from environment"
grep -Fq 'Invalid service name loaded from environment/profile' "$tmp/wrapper-env.out" || fail "wrapper did not report environment/profile service-name rejection"

printf '%s\n' 'export LIMONATA_SERVICE_NAME="bad/name"' > "$tmp/home/.bash_profile"
set +e
printf '\n' | env -u LIMONATA_SERVICE_NAME HOME="$tmp/home" bash "$wrapper" >"$tmp/wrapper-profile.out" 2>&1
status=$?
set -e
[ "$status" -ne 0 ] || fail "wrapper accepted invalid service name from profile"
grep -Fq 'Invalid service name loaded from environment/profile' "$tmp/wrapper-profile.out" || fail "wrapper did not report profile service-name rejection"

# A failed reviewed-release download must exit before any sudo/systemctl action.
mkdir -p "$tmp/update-home/go/bin" "$tmp/fake-bin"
: > "$tmp/update-home/.bash_profile"
cat > "$tmp/update-home/go/bin/limonatad" <<'EOF'
#!/bin/bash
echo "v0.3.5"
EOF
chmod +x "$tmp/update-home/go/bin/limonatad"
cat > "$tmp/fake-bin/curl" <<'EOF'
#!/bin/bash
exit 22
EOF
cat > "$tmp/fake-bin/sudo" <<EOF
#!/bin/bash
echo invoked >> "$tmp/sudo-called"
exit 99
EOF
chmod +x "$tmp/fake-bin/curl" "$tmp/fake-bin/sudo"

set +e
printf 'yes\n' | HOME="$tmp/update-home" PATH="$tmp/fake-bin:$PATH" bash "$updater" >"$tmp/update-download.out" 2>&1
status=$?
set -e
[ "$status" -ne 0 ] || fail "legacy updater succeeded despite failed release download"
[ ! -e "$tmp/sudo-called" ] || fail "legacy updater touched sudo/systemctl after failed release download"

echo "Operator hardening contract checks passed."

# Valley of Limonata — Usage Guide

How to run the tool, navigate it, and understand each menu option.

## Running the tool

Run the reviewed wrapper directly:

```bash
(
    tmp=$(mktemp -d) || exit 1
    trap 'rm -rf -- "$tmp"' EXIT
    curl -fsSL https://raw.githubusercontent.com/hubofvalley/Valley-of-Limonata-Testnet/d56b8d241569ddd52ff2fa10dcd455aaefb918f4/resources/valleyofLimonata.sh -o "$tmp/valleyofLimonata.sh" || exit 1
    (cd "$tmp" && printf '%s  %s\n' '073463268bd14f2f02b4c35d378d2ea994cda650972f92ecd7093897684f1d88' 'valleyofLimonata.sh' | sha256sum -c -) || exit 1
    bash "$tmp/valleyofLimonata.sh"
)
```

The URL is pinned to the reviewed wrapper commit. The command downloads the
complete wrapper and verifies its SHA-256 before execution; download or checksum
failure prevents the wrapper from running.

Reviewed wrapper SHA-256: `073463268bd14f2f02b4c35d378d2ea994cda650972f92ecd7093897684f1d88`.

The wrapper downloads child scripts from immutable commit URLs with `curl -fsSL`
when run this way, then checks each file against its pinned SHA-256 and refuses
mismatches or failed downloads. A local clone remains supported too.

On first run, the script shows its privacy and safety statement before asking for a
**service name** (default `limonatad`). It saves the validated name to
`~/.bash_profile`. A service name loaded from the environment/profile is subject
to the same character allow-list and causes a fail-closed exit if invalid. Run
the script as the same user that owns `~/.limonatad`.

The wrapper forces `LIMONATA_HOME=$HOME/.limonatad` for CLI calls because the
upstream binary can otherwise fall back to its `evmd` default home. New Valley
installs expose the command at `~/go/bin/limonatad`, matching Valley of Story.

## Navigation

- Choose an option by typing the number + letter together, for example `1a`.
- Normal confirmations require `yes` or `no`; destructive actions require the
  exact words shown by the tool, such as `DELETE`.
- After exiting, run `source ~/.bash_profile` if you want newly written variables
  in the current shell.

## Menu options explained

### 1. Node Interactions

| Option | What it does | Risk | When to use |
|---|---|---|---|
| **1a. Deploy Limonata Node (fresh only)** | Installs the reviewed release and pinned Cosmovisor, validates configuration, and starts a new service. Refuses existing node homes, binaries, units, symlinks, and unverifiable systemd state before installation. | **Fail-closed:** never deletes or replaces an existing installation. | First-time setup only; existing operators must use a separately reviewed recovery or upgrade plan. |
| **1b. Update Limonata Binary** | On new Valley installs, detects that `~/go/bin/limonatad` points to Cosmovisor `current` and refuses direct binary replacement. If the current target is already v0.3.6 it exits cleanly. The legacy direct-binary path accepts only reviewed v0.3.6 metadata and verifies the pinned signing-key fingerprint, signed checksum file, pinned artifact SHA-256, and reported version before stopping the service. | Direct replacement of a Cosmovisor `current` binary is blocked; a legacy update fails closed before service changes if release verification fails. | Check whether a current Valley node needs a reviewed upgrade. |
| **1c. Add Peers** | Edits `persistent_peers` in `~/.limonatad/config/config.toml`. | Configuration change. | Peer/connectivity repair. |
| **1d. Show Node Status** | Verifies the local Cosmos chain ID and a positive, bounded decimal block height before comparing against the configured EVM RPC, which must return the expected `eth_chainId`. Invalid local status never triggers a cross-network comparison. `catching_up=false` alone does not prove a fresh network tip. | Read-only, wrong-chain or malformed-height fail-closed; ambiguous sync state remains UNKNOWN. | Inspect reported sync progress without treating a stale or wrong-network node as fully synced. |
| **1e. Show Node Logs** | Live-tails the configured systemd unit. | Read-only. | Debugging or watching sync. |

### 2. Validator/Key Interactions

| Option | What it does | Risk | When to use |
|---|---|---|---|
| **2a. Create/Recover Operator Key** | Creates a local key or recovers one from a mnemonic. | **Key operation.** | Before validator creation or after deliberate recovery. |
| **2b. Show Validator Consensus Pubkey** | Prints the consensus public key. | Read-only. | Build or verify `validator.json`. |
| **2c. Create Validator** | Checks that local RPC reports the configured chain ID, a positive block height, and `catching_up=false`, before collecting validator details and again immediately before submission. Builds `validator.json` and broadcasts only after confirmation. These local checks do **not** prove a fresh network tip. | **On-chain transaction; fail-closed when local network identity is unknown or mismatched.** | Only after independently verifying current testnet health and local block freshness. |
| **2d. Query Balance** | Queries balances for a key or address. | Read-only. | Verify funding. |
| **2e. Delegate Tokens** | Delegates after validation and explicit confirmation. | **On-chain transaction.** | Self-stake or delegation. |
| **2f. Query Validator Status** | Queries bonding status, tokens, and commission. | Read-only. | Validator monitoring. |

### 3. Node Management

| Option | What it does | Risk | When to use |
|---|---|---|---|
| **3a. Restart Limonata Node** | Restarts the configured Cosmovisor-backed systemd service. | Brief downtime. | After configuration changes. |
| **3b. Stop Limonata Node** | Stops the service. | Node downtime. | Maintenance. |
| **3c. Delete Limonata Node** | Stops/disables the service and deletes the node home and binary link after `DELETE`. | **Destructive.** | Deliberate decommission only. |
| **3d. Backup Validator Key** | Copies `priv_validator_key.json` to `$HOME` with mode `600`. | Creates a sensitive local backup. | Immediately after deploy and before destructive work. |

### 4–6

Option 4 shows official endpoints and useful links. Option 5 shows the in-tool
operator guidelines. Option 6 exits.

As of 2026-11-14, `https://rpc.limonata.xyz` reports EVM chain ID `20777`
(`0x5129`), while this project targets testnet `10777` (`0x2a19`). The
`LIMONATA_EVM_RPC` setting can point to a separately verified testnet EVM RPC,
but a successful HTTP response alone does not qualify it as a testnet witness.
If no matching RPC is available, the menu shows network height/gap as unknown
instead of displaying a misleading cross-network comparison. This check does
not establish that the local node is fresh or that the testnet is healthy.

## Fresh-install binary and Cosmovisor model

Valley currently pins:

- Limonata: `limonata-v0.3.6`
- source commit: `effa377d673fc6f0fb307a78ca54e037e53060f7`
- artifact SHA-256: `39ff376963498de120604c273d50751afc005ebeec9cbcca88c0f732eff56125`
- release-signing fingerprint: `A45380198F390AF69126AE12E4ECEC477C1735FB`
- Cosmovisor: `v1.7.3`
- Cosmovisor Linux AMD64 artifact SHA-256: `3df6ef38cf976b00d226f391dc6866b8dc4040fc2f1b4a780d248f6e1cc9332e`
- Valley source-build Go toolchain: `1.26.8`
- Fresh installs use the pinned official Cosmovisor release artifact; Go is only installed when the operator selects the Limonata source-build path.
- operator-facing binary: `$HOME/go/bin/limonatad`

The v0.3.6 source intentionally preserves legacy behavior before its coordinated
upgrade gate and upstream reports successful `genesis -> head` replay without
app-hash divergence. Valley therefore puts v0.3.6 in
`~/.limonatad/cosmovisor/genesis/bin/limonatad` for a fresh deployment.

The command users run is:

```text
$HOME/go/bin/limonatad
  -> $HOME/.limonatad/cosmovisor/current/bin/limonatad
```

For a full block-1 replay, the installer also pre-stages the same pinned binary
under these Limonata upgrade names:

```text
valgrant-v1
encmempool-threshold-vpcap-v1
gassponsor-security-caps-v1
encmempool-transparent-dkg-v1
encmempool-dkg-dealing-retention-v1
encmempool-strict-concentration-v1
```

This is specifically a **fresh/replay path**. It does not override upstream live
validator coordination rules. Upstream v0.3.6 is a consensus-breaking coordinated
upgrade at block `1,650,000`; an already-running validator should not activate it
outside the network's coordinated upgrade flow.

Cosmovisor auto-downloads are disabled. Do not replace `~/go/bin/limonatad`
with an arbitrary binary; it must remain the symlink to Cosmovisor `current`.
The Valley wrapper similarly refuses to execute its installer/updater child
scripts unless their local SHA-256 matches its reviewed pins.

## Recommended first-time flow

1. Only deploy with verified testnet genesis provenance. Use `1d` to inspect the local chain and block time, and independently verify the current testnet tip before continuing. `catching_up=false` alone does not establish network freshness or validator readiness.
2. `3d` back up the validator key immediately.
3. `2a` create the operator key, fund it from the faucet, and confirm with `2d`.
4. `2c` create the validator and confirm with `2f`.
5. Build a reliable track record, then follow the current Limonata validator
   application process.

## Installer choices

- **Prebuilt (`p`)**: downloads the exact v0.3.6 release, checks the pinned GPG
  fingerprint, verifies the signed checksum file, and compares the artifact to
  the Valley-pinned SHA-256.
- **Source (`s`)**: clones tag `limonata-v0.3.6` and refuses to build unless it
  resolves to the pinned full commit.
- **Transaction indexer ON**: keeps `indexer = "kv"`; OFF uses `"null"`.
- **Custom pruning ON**: uses `keep-recent=100` and `interval=19`.
- **State sync ON**: starts from trusted state only after the official CometBFT
  RPC and a distinct witness RPC agree on the same trusted commit. If either
  endpoint is unhealthy, on the wrong chain, has a missing or stale latest-block
  timestamp (older than 600 seconds or more than 60 seconds in the future), or
  disagrees on the hash, the
  installer refuses state sync and offers normal genesis sync instead. If you
  explicitly want to execute from block 1, choose state sync OFF.
- **Genesis source change (2026-11-13)**: the upstream mutable genesis URL now
  serves another chain. The testnet installer verifies the pinned testnet
  checksum and chain ID before staging binaries or initializing the node, and
  refuses installation while no reviewed testnet genesis is available. Do not
  bypass this guard or substitute mainnet genesis.
- **UFW ON**: preserves the SSH port you provide and opens the selected Limonata
  P2P port.

## Safety notes

- Never share private keys or mnemonics.
- Menu 3c refuses node deletion when stopping or disabling the service fails,
  when the service is not positively verified inactive, or when systemd unit
  removal/reload fails. It does not treat unknown service state as proof that
  the signer stopped, or remove an unmanaged global limonatad binary.
- Menu 3d backs up only the validator key; that does not preserve last-sign
  state. File-based CometBFT signers normally track the last signed height,
  round, and step in data/priv_validator_state.json; remote signers maintain
  their own anti-double-sign state. Never run the same consensus key on two
  active signers or restore it with stale/missing signing state. Use a reviewed
  recovery or migration procedure before destructive decommissioning.
- Testnet tokens are valueless.
- Staking transactions use `1000000000aLIMO` gas price in the Valley flow.
- Audit operational scripts before running them, especially delete, recovery, and upgrade paths.

last updated by: John

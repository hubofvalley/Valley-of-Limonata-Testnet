# Valley of Limonata - Testnet

Interactive terminal tool by **Grand Valley** to deploy and manage a Limonata testnet validator node.

## System Requirements

| Category  | Requirements |
| --------- | ------------ |
| CPU       | 2+ vCPU      |
| RAM       | 4+ GB        |
| Storage   | 50+ GB SSD   |
| Bandwidth | 100+ MBit/s  |

Supported platform: Linux x86_64 (AMD64).

- Chain: `Limonata Testnet`
- Chain ID: `limonata_10777-1` (EVM chain ID: `10777`, hex `0x2a19`)
- Native denom: `aLIMO` (1 LIMO = 10^18 aLIMO)
- Binary command: `~/go/bin/limonatad`
- Reviewed release: `limonata-v0.3.6` (`effa377d673fc6f0fb307a78ca54e037e53060f7`)
- Process manager: Cosmovisor (`v1.7.3`, pinned official release artifact)
- Cosmovisor executable: `~/.local/libexec/valley-of-limonata/cosmovisor` (never overwrites a host-global binary)
- Active binary target: `~/.limonatad/cosmovisor/current/bin/limonatad`
- Service: `limonatad.service`
- Genesis: the former public URL https://limonata.xyz/genesis.json now serves
  mainnet (`limonata_20777-1`); it is **not** a testnet bootstrap source.
- Faucet: https://faucet.limonata.xyz

Fresh Valley installs use the official `v0.3.6` binary as the Cosmovisor genesis
binary. The operator-facing command lives at `~/go/bin/limonatad`, matching the
Valley of Story convention, and is symlinked to Cosmovisor's active `current`
binary. Upstream v0.3.6 is intentionally replay-compatible with pre-upgrade
history and was tested by Limonata from genesis to head without app-hash
divergence. Valley also pre-stages that same pinned binary under the historical
Limonata upgrade names needed during a full genesis replay. Automatic binary
downloads are disabled.

This does **not** mean an already-running validator should activate a coordinated
upgrade early. For live validators, follow the on-chain upgrade height and the
upstream release instructions.

Network notes: no staking inflation (`x/mint` disabled) — validators earn a share
of network transaction fees plus commission. Protocol-sponsored gas does not apply
to staking transactions; staking commands require a gas price of
`1000000000aLIMO`. Testnet tokens are valueless.

## Run

Run the tool with the reviewed wrapper. The wrapper uses an immutable commit,
downloads child scripts with fail-closed curl flags when needed, and verifies
their pinned SHA-256 before executing them.

```bash
(
    tmp=$(mktemp -d) || exit 1
    trap 'rm -rf -- "$tmp"' EXIT
    curl -fsSL https://raw.githubusercontent.com/hubofvalley/Valley-of-Limonata-Testnet/d687424107646aed4b03d53725311ef8e84b0fb9/resources/valleyofLimonata.sh -o "$tmp/valleyofLimonata.sh" || exit 1
    (cd "$tmp" && printf '%s  %s\n' 'dcce4ffbd6bc660e8a288e913600d9bffe8fc3257309a388af539c7f3a90d49a' 'valleyofLimonata.sh' | sha256sum -c -) || exit 1
    bash "$tmp/valleyofLimonata.sh"
)
```

The URL is pinned to the reviewed wrapper commit. The command downloads the
complete wrapper and verifies its SHA-256 before execution; download or checksum
failure prevents the wrapper from running.

Reviewed wrapper SHA-256: `dcce4ffbd6bc660e8a288e913600d9bffe8fc3257309a388af539c7f3a90d49a`.


## Documentation

- **[Usage guide — every menu option explained](docs/usage.md)**
- [Manual node guide (commands behind the menu)](docs/node-guide.md)

## Features

- Deploy Limonata node on a fresh host only with pinned v0.3.6, private Cosmovisor, validated ports, optional two-RPC state-sync verification, UFW, and systemd
- Keep the user-facing `limonatad` command in `~/go/bin`, symlinked to Cosmovisor `current`
- Verify the official v0.3.6 artifact with pinned SHA-256 plus the official GPG signing fingerprint
- Verify wrapper child scripts against pinned SHA-256 values before execution
- Pre-stage replay-safe v0.3.6 across known historical Cosmovisor upgrade slots for genesis sync
- Protect Cosmovisor-managed nodes from direct replacement and verify reviewed legacy updates with the same signed-release trust contract
- Add/reset persistent peers
- Node status (block height, catching_up) and live logs; block-height comparisons
  require a matching local Cosmos chain ID, a safe local height, and the expected
  remote EVM `eth_chainId`. Ambiguous state is reported as UNKNOWN.
- Create/recover operator key, show validator consensus pubkey
- Create validator (guided `validator.json` + `tx staking create-validator`)
- Query balance, delegate tokens, query validator status
- Backup validator key, restart/stop/delete node

The installer now refuses existing node data, binaries, symlinks, and uncertain
systemd unit state before any installation work. It never offers an automatic
redeploy or deletes validator signing state. Restoring or migrating an existing
validator requires a separate, reviewed procedure.

**Network boundary (2026-11-14):** Limonata published a separate mainnet
startup package (`v0.4.0-mainnet.3`, chain `limonata_20777-1`) on 2026-11-12.
The former public testnet EVM RPC currently answers `eth_chainId=0x5129`
(20777), not 10777. Valley is still testnet-only; a responsive mainnet RPC
must not be used to measure testnet sync progress. Its status view therefore
refuses a height from an RPC with an unexpected or unverified chain ID. The
testnet installer likewise rejects a wrong-chain genesis before node setup;
no mainnet migration or testnet restore is implied.

As rechecked on 2026-11-27, `VERSIONS.json` reports both `network_facts.genesis_url`
and `network_facts.public_rpc` as `UNKNOWN`: consumers must not use these
values as URLs. The retained genesis SHA-256 is the reviewed testnet pin,
not proof of download availability. The state-sync RPC field is a candidate
only; verify an independent quorum before using it.

## Recommended validator flow

1. `1a` Deploy node; use `1d` to inspect local status, then independently verify testnet identity and block freshness. `catching_up=false` alone is not proof of readiness.
2. `3d` Backup `priv_validator_key.json` immediately
3. `2a` Create operator key, fund it via https://faucet.limonata.xyz
4. `2c` Review and submit the create-validator transaction
5. Build a reliable track record, then apply at https://limonata.xyz/#validator
   with the valoper address and a new, never-funded grant-wallet address

## Connect with Grand Valley

- X: https://x.com/bacvalley
- GitHub: https://github.com/hubofvalley
- Email: letsbuidltogether@grandvalleys.com

**Let's Buidl Limonata Together - Grand Valley**

last updated by: John

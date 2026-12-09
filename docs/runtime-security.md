# Limonata runtime security preflight

`resources/limonata_runtime_security.sh` is a read-only configuration and binary
preflight for a Limonata node. It is intentionally narrower than a general
vulnerability scanner: it evaluates only security findings that have been
independently mapped to the exact runtime evidence the checker can establish.

Run it from a repository checkout:

```bash
bash resources/limonata_runtime_security.sh
```

The checker does not restart services, edit configuration, inspect private keys,
change firewall rules, or submit transactions.

## What it checks

### Reviewed Limonata release source

The current reviewed release contract is `limonata-v0.3.6`, commit
`effa377d673fc6f0fb307a78ca54e037e53060f7`.

Cosmos EVM published critical advisory
[`GHSA-367m-g444-9mg3`](https://github.com/cosmos/evm/security/advisories/GHSA-367m-g444-9mg3)
for a non-atomic `StateDB.Commit` path. The exact Limonata v0.3.6 commit was
checked rather than classified from its custom version number:

- Limonata v0.3.6 `x/vm/statedb/statedb.go` is source-identical to the same file
  in affected Cosmos EVM v0.7.2 and writes the final commit directly to the
  transaction context;
- Limonata v0.3.6 `x/erc20/keeper/ibc_callbacks.go` is also source-identical to
  the affected Cosmos EVM v0.7.2 callback path that can swallow a failed refund
  reconversion; and
- patched Cosmos EVM v0.7.3 stages the final StateDB writes in a cache context
  and publishes them only after the complete commit succeeds.

For that exact reviewed Limonata commit, the preflight therefore reports a hard
security finding until Limonata publishes a coordinated release carrying an
equivalent atomic-commit fix.

When that exact source is active, the checker also performs a read-only
live-chain correlation against the configured Limonata REST endpoint. It first
proves the expected chain ID and application version, then reads:

- `x/erc20` `enable_erc20` and `permissionless_registration`;
- enabled token-pair metadata, reporting only the count of enabled IBC-denom
  pairs; and
- IBC channel state, reporting the count of open `transfer` channels.

If ERC20 conversion and permissionless registration are both enabled and at
least one ICS20 transfer channel is open, the preflight reports that the
**observable published advisory preconditions are present**. This is stronger
operational evidence than source equivalence alone, but it still does not
execute the exploit or claim that exploitation has occurred.

The live queries are deliberately fail-closed: an unreachable REST endpoint,
unexpected chain/version, or malformed response becomes `UNKNOWN` and is never
treated as proof that the live preconditions are absent. Node info must be a
single JSON object containing nonempty string chain ID and application version
fields; separate documents cannot be combined to establish endpoint identity.
ERC20 params must be a
single JSON object containing actual JSON booleans for both fields; quoted
boolean strings and multiple JSON documents are not evidence. The two list
queries are bounded to one page each; missing or malformed arrays, missing pagination
objects, malformed entries, or a non-empty continuation key produce `UNKNOWN`
rather than a partial count or an absence verdict. A valid empty array with
a complete pagination object is counted as zero. The exact-source hard failure
is retained even when live correlation is unknown. `LIMONATA_REST` can be
overridden when an operator prefers another trusted read-only endpoint.

A binary claiming v0.3.6 with a different or missing commit is `UNKNOWN`; the
checker refuses to transfer the verdict to different source. Other Limonata
versions are not automatically classified by this release-specific rule.

### Cosmos SDK security patch line

The exact reviewed Limonata v0.3.6 source pins `github.com/cosmos/cosmos-sdk`
v0.54.3. The [Cosmos SDK v0.54.5 release notes](https://github.com/cosmos/cosmos-sdk/releases/tag/v0.54.5)
(2026-11-14) retract v0.54.0 through v0.54.4 and require a coordinated
chain upgrade from v0.54.x to v0.54.5. This is an upstream patch-line
reference, not an approved Limonata runtime version.

For the exact reviewed Limonata v0.3.6 commit, the preflight therefore reads the
embedded Cosmos SDK version from `go version -m`. An exact v0.54.3 match is a
security-readiness failure until Limonata publishes an authenticated coordinated
release that incorporates the relevant fixes. Missing or different build
metadata is `UNKNOWN`, not `PASS`. A replacement (`=>`) for the SDK module,
including a local directory replacement, also yields `UNKNOWN` for this
patch-line check: the original `dep` version does not identify the linked
SDK code. The independent exact-source StateDB hard failure remains in effect.

This is deliberately a **patch-line readiness finding**, not a claim that any
particular Cosmos SDK vulnerability is exploitable on Limonata. The upstream
patch release is state breaking, so operators must not self-rebuild or swap the
validator dependency independently of a coordinated Limonata release.

### gRPC-Go runtime dependency

- reads `google.golang.org/grpc` from the active Go binary with
  `go version -m` rather than assuming the dependency from a release name;
- reports `UNKNOWN` when Go build metadata shows a module replacement (`=>`),
  because the original `dep` version does not prove which gRPC code was built;
- evaluates that embedded version against `CVE-2026-84304 /
  GHSA-vp52-pcj8-j9qc`, whose published affected range is gRPC-Go `<=1.83.0`
  and whose first fixed version is `1.83.1`;
- if the binary is in the affected range, checks the `[grpc]` enable/address
  settings in `app.toml` and fails when the configured listener is non-loopback;
- reports a warning when an affected gRPC-Go version is present but the listener
  is loopback-only, so operators can track the release risk without treating a
  local-only listener as proven remote exposure.

### Zstd decoder dependency version

The reviewed Limonata v0.3.6 `go.mod` pins the indirect module
`github.com/klauspost/compress v1.18.6`. The upstream high-severity
[`GHSA-fpmh-frq8-7rj8`](https://github.com/klauspost/compress/security/advisories/GHSA-fpmh-frq8-7rj8)
describes a panic when decoding specially crafted, untrusted zstd frames. The
published affected range is through v1.20.1, with v1.20.2 as the first fixed
version. An upstream Limonata PR proposing v1.18.7 does not resolve this
advisory's version boundary.

The checker uses the **active binary's** `go version -m` dependency metadata,
not just `go.mod`, to classify this one version boundary. An affected embedded
version produces `WARN`; patched versions produce `PASS` for this advisory only;
missing, unparseable, or replaced module metadata produces `UNKNOWN`. The presence of
an affected library does **not** establish that the Limonata runtime actually
accepts attacker-controlled zstd frames. This preflight does not try to trigger
the panic, inspect confidential inputs, or recommend an unofficial validator
rebuild. Actual runtime reachability remains a separate upstream-review task.

### EVM JSON-RPC signing surface

The checker inspects `[json-rpc]` HTTP/WS listeners. A non-loopback listener with
`eth` or `personal` enabled is reported as a warning because Limonata upstream
PR #13 documents a server-side signing risk when that configuration is also
combined with a non-empty keyring. This preflight deliberately does **not**
inspect keyring contents, so it does not claim that the full PR #13 condition is
met.

## Result semantics

- `PASS` - the specific check was proven safe for the condition being tested.
- `WARN` - a verified risk signal exists but the checker did not prove an
  immediately exploitable runtime condition.
- `FAIL` - a verified hard security finding applies to the exact evidence the
  checker established, such as the reviewed v0.3.6 StateDB source finding or an
  affected gRPC-Go server configured on a non-loopback listener.
- `UNKNOWN` - required binary metadata or configuration could not be established.
  Unknown state is not silently treated as ready.

Exit codes are `0` for no hard failures/unknowns (warnings may exist), `1` for a
hard failure, and `2` when a required check is unknown and no hard failure exists.

## Scope and limitations

This preflight does not prove that a service is reachable from the public
internet. Reverse proxies, containers, network namespaces, NAT, and systemd or
CLI flag overrides can change effective exposure beyond what `app.toml` alone
shows. Treat a non-loopback configuration as a reason to review the complete
network path, and treat a loopback result as configuration evidence rather than
an external reachability proof.

The source-level StateDB verdict is deliberately pinned to the exact reviewed
Limonata v0.3.6 commit. It does not infer vulnerability from Limonata's version
number alone and does not substitute for upstream vulnerability coordination.
The live REST correlation is evidence about current public chain state, not a
proof of endpoint independence, public exploit reachability, successful attack,
or compromise. Do not build or deploy an unofficial validator binary merely to
incorporate an upstream security patch; wait for a coordinated, authenticated
Limonata release.

Likewise, a dependency version newer than one affected range only closes that
specific advisory check. It does not certify the entire binary or node. Always
use the coordinated, authenticated Limonata release path.

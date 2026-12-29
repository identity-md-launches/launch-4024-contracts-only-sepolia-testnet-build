# Verification map

The required compiler and settings are pinned in the root `foundry.toml`. Tests use only local
fixtures and vendored libraries. No test reads/sets environment variables, opens a fork, or requires
a live service. CLI profiles/seeds are selected externally. The authoritative ABI's original bytes,
the compiled interface's agreement with it, and every vendored file's whitespace-free content hash
against its upstream tag are checked by `script/check_sources.py`.

| Requirement | Meaningful successful operations | Explicit failure/adversarial cases | Stateful model |
| --- | --- | --- | --- |
| Paper identity/uniqueness | Full Proof payloads and arbitrary URI strings; IDs from raw 32-byte merkle hash | Wrong ID, repeated root after transfer, altered proof/recipient on repeat, zero/rejecting NFT recipient | Independent original proof/pack hashes and merkle-use checks after every generated action |
| Verified-root registration | Owner registers, replaces and withdraws; any payer mints the registered payload to the registered recipient; authority follows two-step ownership | Pre-mint of the brief's published root, redirected recipient, each altered proof field, altered pack/corrections URI, bytes shifted between URIs, zero recipient, stranger register/unregister, register/unregister after mint | Every minted token's stored commitment equals the ghost commitment of its registration; unregistered, mismatched and withdrawn roots never mint or move fees |
| Zero custody/exact payment | Root mints, expansions, zero-price constructors, preexisting forced ETH | Under/overpayment, direct receive/fallback including zero, rejecting Safe, rejecting NFT receipt, receiver/treasury reentrancy, forced reinjection | Both balances zero; Safe balance equals all successful fees plus injected ETH; failures cannot move fees |
| Tile range/occupancy/cap | Tile zero, final valid tile, arbitrary valid uint64 IDs, root and child mints | Exact limit, uint64 max, duplicate root/child across parents, transferred occupied tile, synthetic full counter | Supply equals ghost count; every stored tile is in range and occupied |
| Mask/expansion rules | Each of five slots, fuzzed slot orders, children expanding, transferred holder, holder contracts without a receiver hook | Every invalid uint8 slot and initial mask, repeated slot, sixth expansion, wrong/missing neighbour, wrong slot orientation, unavailable/changed resolver, approved operator or nonholder | Exact ghost masks and child links; bit zero persists; no high bits; at most five children; child parent IDs and fixture adjacency match |
| Proof/corrections authority | Safe corrections with exact MetadataUpdate event, empty corrections, accepted owner handover | Holder/operator/stranger and pending/old owner corrections; nonexistent token | Proof and pack remain original; corrections match only successful owner actions |
| Royalties | Both receivers always Safe; 200 bps floors correctly | Explicit uint256 max; full-range sale prices; arbitrary/nonexistent royalty token IDs | Fixed receiver/rate checked for zero, max and generated prices |
| ERC-6551/dependencies | Canonical registry prediction and local actual CREATE2 deployment; stable address through transfers | Missing implementation/registry, wrong/no-code dependency, removed/changed code, repeated/unauthorized configuration | Address matches independent CREATE2 reference for every minted tile |
| Consent/governance | Holder sets/clears independent flags | Nonholder/operator flags; failed transfers preserve flags | Flags mirror holder actions and clear on every successful transfer, including self-transfer |
| Factory launch | Both constructors in a single CREATE2 factory call with explicit Safe owner/treasury | Zero owner/treasury, nonzero constructor value, reachable forbidden opcode scan | Separate deterministic unit rehearsal, no network assumptions |

The named suites are `PaperTest`, `RegistrationTest`, `TilesTest`, `CommonTest`, `PaymentsTest`,
`ConfigurationTest`, `DeploymentTest`, `PropertiesTest` and `EinInvariantsTest`. The property suite
contains 14 fuzz functions and the registration suite one more. The invariant suite has five
assertions, grouped into one campaign by Foundry 1.9.0, and 14 targeted stateful actions. It excludes getters and arbitrary inherited cheatcode helpers from
the action selector set. Expected invalid calls must fail with the correct custom-error selector;
unexpected handler reverts fail the suite. A ghost model tracks original proof/URI hashes, ownership,
flags, parent/child links, masks, account addresses, supply and fees independently of contract storage.

All campaigns are seeded with a paper, a root and one child to avoid empty-state vacuity. Successful
and invalid actions are then interleaved. Some inapplicable actions return without changing state
(for example expanding a full tile); unit/fuzz tests independently cover those errors and every slot.
The default campaign is 256 runs x 128 calls = 32,768 generated actions. Tests run with the assignment
seed `0x6909fc02a2ce8a1daa98346850885a7b983d6ed231f1a87898bc594c9e3aaacc`.

## Reading the logs

`docs/verification` contains the actual final build, test, coverage and integrity records. The
standard optimized build/test is the deployment build. Foundry disables optimizer/via-IR for coverage;
coverage is supplementary instrumentation, not a different deployment configuration. Coverage runs
exclude the invariant contract because it is checked separately in the optimized full test run.
That makes the handler's aggregate coverage zero in that report; application-file metrics are the
relevant ones. Vendored library coverage is not claimed.

The supply-counter boundary test deliberately uses a storage fixture to avoid 732 trillion mints;
it does not claim that a partially occupied map with a full counter can arise naturally. The test
for forced ETH during a callback uses a test-only force-send opcode and verifies real rollback;
that opcode is not in either application. Foundry's chainId cheatcode is limited to uint64, so the
chain-ID fuzz input respects the tool's limit; sale-price fuzzing covers the entire uint256 range.

The supplied protected tests require deployment-service environment/manifest data and an owner-check
import not present in this checkout. They were read, not modified or claimed as executed. The local
factory test reproduces their runtime/size checks without environment inputs and verifies explicit
Safe ownership. The service's exact protected checks remain its responsibility after manifest creation.

These tests establish behavior over the exercised state space. They do not establish the scientific
validity of a paper, the missing canonical CASPr geography, live PSTAccount compatibility, operation
of the actual Sepolia Safe, or the existence of deployment/explorer receipts. Those boundaries are
explicit in the main README and deployment handoff.

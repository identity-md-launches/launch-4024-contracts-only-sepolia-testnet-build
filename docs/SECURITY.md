# Application security review

This is the implementer's local adversarial review, not an independent audit or a claim of formal
verification. It uses the supplied pinned eth-security reference as background. The network's
independent review and deployment checks remain necessary.

## Privileges and trust boundaries

- The initial Safe is both owner and immutable treasury. A factory/deployer receives neither role.
  Ownable2Step controls administrative succession; the original treasury never follows ownership.
- Paper registration is owner-only: `registerPaper` fixes the one payload `mint` accepts for a root,
  and can be replaced or withdrawn only while that root is unminted. The owner is therefore the
  verifier of record for every paper; nothing the owner does can alter a minted token's proof or pack.
- Paper corrections are owner-only. Proof fields, pack URI, fees, royalties and treasury have no
  external mutation functions. Both collections have no burn, rescue, pause, proxy or upgrade path.
- Tile account and adjacency dependencies are installed by the owner once, with events, a nonzero
  code requirement and pinned runtime hashes. This is the explicit resolution of missing external
  definitions. Their absence blocks only account prediction/expansion, not paid root minting.
- Holder flag setters and expansion use `ownerOf`, not `isApprovedForAll`/token approvals. ERC-721
  operators retain ordinary transfer powers. Transfers clear consent/governance flags atomically.
- Renunciation is disabled; a pending two-step transfer can be cancelled by proposing zero.
- The owner/treasury address the brief names is, on Sepolia, an externally owned account (no code,
  read 2026-12-29) and on Mainnet an EIP-7702 delegated EOA. All owner powers and proceeds rest on
  that single key; see "Owner and treasury account" in the main README.

Concrete failure attempts include pre-minting a published root before registration, minting a
registered root to another recipient or with altered proof fields/URIs, strangers registering or
unregistering, re-registering a minted root, NFT holders/operators changing corrections, the Safe expanding
somebody else's tile, an approved operator expanding, a former holder expanding after transfer,
unauthorized dependency installation, repeated installation, and replacement after owner succession.
All have dedicated rejection tests. State handlers mix unauthorized calls with successful actions.

## ETH and callbacks

The public payable surfaces are paper mint, tile root mint and tile expansion. All use
`nonReentrant`, exact-price checks and effects before NFT delivery/treasury calls. Every call to
the shared internal `_forwardPayment` is inside such a guarded operation. That helper forwards the
full balance to the permanent beneficiary and checks both the call result and resulting balance.

Tests exercise malicious ERC-721 receivers and treasuries calling back into mint/expand. Inner
calls reject with OpenZeppelin's reentrancy error; outer valid operations can complete only with
one intended mint/expansion and exact treasury proceeds. Rejecting recipients/treasuries revert
all state. Expansion delivers the child to the caller, which already holds the parent, with `_mint`
and so makes no receiver callback at all: a holder contract without `onERC721Received` can expand,
and there is nothing for a receiver to re-enter on that path. Paper mint and tile root mint, whose
recipient is a third party, keep `_safeMint`. The treasury uses an unrestricted-gas call,
not Solidity's 2,300-gas `transfer` stipend, so Safe execution can consume its required gas.

The force-send callback test installs a test-only 22-byte `PUSH20 target; SELFDESTRUCT` fixture.
Its real EVM balance transfer participates in rollback; neither application contains that opcode.
It proves a treasury reinjecting ETH causes `UnexpectedBalance` and complete rollback. Other tests
inject preexisting balances and confirm successful operations forward them without leaving dust.

The invariant is intentionally scoped to completed successful payable operations and ordinary
sequences starting at zero. Forced ETH received while idle cannot be prevented by receive/fallback,
and can remain until the next successful operation. This is a property of the EVM, not a discretionary
withdrawal right. Failed operations preserve any preexisting balance. A reverting/unavailable Safe
blocks paid minting/expansion; there is no alternative payee or custody fallback.

Foundry's build lint can flag the internal unrestricted ETH call as `reentrancy-eth` because it does
not account for the guard at each caller. The guard is present on all three call sites and both
callback origins are tested. Its `incorrect-strict-equality` warning on the zero-balance postcondition
is the requested guarantee: forced ETH is forwarded first and unexpected reinjection intentionally
reverts. Its `unsafe-oz-erc721-mint` warning points at the deliberate `_mint` in expansion described
above. These warnings are not suppressed. Slither and Mythril were not run in this worker task.

## Identity, supply and arithmetic

Paper IDs hash one fixed-size bytes32 input with Solidity's standard keccak256. No custom
cryptography or signature mechanism exists. The merkle-use flag is set before callbacks and never
cleared. ERC-721 existence adds a second collision/duplicate check. The contract has no method
which can update any Proof field or the pack URI after mint.

The registration commitment is `keccak256(abi.encode(to, p, keccak256(packURI),
keccak256(correctionsURI)))`: static words plus two separately hashed strings, so no two different
payloads encode alike (no packed encoding of adjacent dynamic values). Mint checks, in order, the
price, the token ID, the duplicate flag, then the registration, and only then writes state. A front
runner holding the full registered payload can do nothing but pay for the registered recipient's
mint. The owner replacing or withdrawing a registration while a mint is pending makes that mint
revert with its payment returned; it cannot change a token that already exists.

Every tile ID is checked against the exact 732433546689075 limit before any occupancy change.
Token ID is tile ID plus one, safely within uint256. Root masks must be exactly one, and only bits
1..5 can subsequently be set. A taken bit never clears, so no path can create a sixth expansion.
All child mints share the same occupancy check as roots. Parent links cannot be injected through
direct mint. The additional supply-counter cap is tested with a synthetic boundary setup because
materializing 732 trillion actual tokens in a test is infeasible. Normal uniqueness/cap behavior is
tested separately without storage manipulation. The tile ID and mask share one packed storage slot.

Royalties use audited OpenZeppelin Math.mulDiv, avoiding ERC2981 v5.0.2's overflowing intermediate
multiply at extremely large sale prices. Full-range fuzzing and the explicit uint256 maximum use the
independent reference `salePrice / 50`. The result cannot exceed the sale price. No percentages,
payments or supply arithmetic use unchecked custom math.

## External semantics not certified by these tests

1. **Paper truth:** the contract enforces that a token records what the owner registered, not that
   the registered commitments are true. The ABI contains no on-chain evidence of Lean execution,
   Mainnet audit settlement or paper contents; that review is the owner's before it registers, and
   validators and buyers can still check packs independently. A wrong registration that is minted is
   permanent. The earlier first-come ordering risk (first payer fixes the record) is closed by the
   registration gate, at the cost of minting no longer being permissionless per root.
2. **CASPr geography:** no canonical encoding/slot/seam specification was supplied. Expansion uses a
   write-once adapter and is disabled until installation. Unit tables and the stateful tree are test
   fixtures, not an invented Earth map. The Safe's selected implementation needs independent semantic
   review. The ABI supplies no bundled-neighbour identity; bit zero is a reservation, not a hidden
   additional token or a claim that a specific neighbour was minted.
3. **PSTAccount:** the address/interface/version was not supplied. The owner must obtain and review
   the actual Sepolia implementation for compatibility with Mainnet PSTAccount. A code-bearing fixture
   in tests is expressly not that implementation. ERC-6551 address computation is independently tested
   against the canonical deployed registry runtime and actual local CREATE2 account creation.
4. **Dependency code hashes:** they detect changed/removed runtime code, not changes in a proxy's
   implementation slot, mutable storage, downstream dependencies or semantics. Do not install proxies
   or mutable governance-controlled dependencies if permanent semantics are required.
5. **Actual Sepolia deployment:** the worker did not broadcast or verify either collection, nor test
   the real Sepolia Safe's control/configuration. The later network deployer must verify those facts
   and produce receipts and explorer verification evidence.

No timestamp-based randomness, transaction-origin authorization, unbounded production loops,
external library linking, raw assembly, delegatecall, arbitrary beneficiary, or admin token/ETH sweep
is present in application source. Constructor and conservative opcode/size rehearsals pass locally.


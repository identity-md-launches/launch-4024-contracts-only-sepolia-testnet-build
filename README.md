# EIN Paper-to-NFT v2 — Sepolia contracts

Two non-upgradeable NFT collections for chain **11155111**, Solidity **0.8.26**. No protocol ERC-20,
collection proxy, custom cryptography, burn, admin withdrawal, fee setter, or custody ledger is included.
Both start at supply zero. The initial owner and permanent treasury are the address the brief names
as the House Safe: **`0x293a101C65A367263141E0F354f1c6fCD190CEf3`** (see **Owner and treasury
account** below for what that address is on chain today).

This repository is the source, tests, and deployment handoff for IMD's subsequent verifier/deployer.
**It has not been broadcast or explorer-verified by this worker. There are no Sepolia deployment
receipts yet.** The network's deployment step supplies the actual addresses, transaction receipts,
and verification results; see [deployment/README.md](deployment/README.md).

Two external definitions were not supplied: the canonical L=18 CASPr adjacency implementation and
the Sepolia implementation compatible with live Mainnet PSTAccount. Following the assignment's
missing-value rule, the Safe installs each **once after launch**. Root mints work immediately.
Expansion and account prediction respectively fail with explicit not-configured errors until those
settings exist. No invented geography or account address is used. See **After launch** below.

## Build and verification

All Solidity dependencies are vendored as ordinary files: OpenZeppelin Contracts **v5.0.2** (only the
required import closure) and forge-std **v1.9.7**. The vendored `.sol` files are stored in this
project's `forge fmt` layout: 39 of the 50 files differ from the upstream tags in whitespace only,
11 are byte-identical, and none differs in anything else. [docs/dependencies.json](docs/dependencies.json)
records, per file, the upstream byte hash and a whitespace-free content hash, and
`script/check_sources.py` compares every committed file with the latter (`--bytes` lists which files
are byte-identical). Licences and source archive hashes are included. No submodules, package installation, fork, RPC connection,
FFI, filesystem cheatcode permissions, or wallet are needed for the build/tests. Foundry must have
the pinned solc installed, as the assignment's verifier does.

```sh
python3 script/check_sources.py
forge build
FOUNDRY_FUZZ_SEED=0x6909fc02a2ce8a1daa98346850885a7b983d6ed231f1a87898bc594c9e3aaacc forge test
forge fmt --check
```

The default profile runs 1,024 cases per fuzz property and 256 campaigns of depth 128 per stateful
invariant, with unexpected handler reverts treated as failures. `FOUNDRY_PROFILE=extended` selects
10,000 fuzz cases and 512 campaigns of depth 256. The tests use local, isolated fixtures and no
environment variables. The CLI seed above is the assignment's required seed.

Test/build records are in [docs/verification](docs/verification). The verification map and limits are
in [docs/VERIFICATION.md](docs/VERIFICATION.md); application review notes are in
[docs/SECURITY.md](docs/SECURITY.md). Foundry tests are bounded evidence, not a mathematical proof
or a substitute for the network's independent review.

## Source of truth

The [original ABI](docs/spec/NEIN-BIN-ABI-20261229.sol.txt) is the byte-for-byte download (3,411
bytes) from the
[specified source](https://pds.ein.place/drop/launch-20261223/formal-publishing/pst-hyper-nft-canon/contracts/NEIN-BIN-ABI-20261229.sol).
Its SHA-256 is `ff2ef31b2572e5fa8efafea6d9b4b6eae54372312ebf1bd596b9f9d1e648835f`. It is stored
with a `.txt` suffix so that no Solidity formatter rewrites it. `src/interfaces/IEin.sol` contains
those interface definitions with an SPDX header, compiler pragma and formatting added;
`script/check_sources.py` checks both the hash and that the two files declare the same ABI.
Additional getters, owner registration/configuration and holder-flag methods do not change the
specified ABI selectors.

The ABI's comment describing the entire Proof as one slot is not a possible Solidity layout:
three bytes32 values plus uint32/uint8 require four storage slots. The exact field order and types
are preserved; only the last two fields pack together.

## Contracts and economics

| Contract | ERC-721 name / symbol | Constructor arguments, in order |
| --- | --- | --- |
| `EinPaperProofNFT` | `EIN Paper Proof` / `EINP` | `address owner_`, `address treasury_`, `uint256 price_` |
| `EinTileBaseV2` | `EIN Tile Base v2` / `EINTB` | `address owner_`, `address treasury_`, `uint256 price_` |

Both constructors are nonpayable, use explicit ownership (never factory/msg.sender/tx.origin), and
make no external calls or external code checks. The immutable owner-independent treasury and mint
price cannot subsequently be changed. A constructor rejects a zero owner or treasury.

The deployment input library is [script/DeploymentInputs.sol](script/DeploymentInputs.sol): both
owner and treasury are the Safe above, and both initial prices are **5,000,000,000,000,000 wei
(0.005 ETH)**. The paper price uses the example requested in the brief; the same opening price was
chosen for tiles. A tile expansion mints one child and costs the same price as a root tile mint.
These are explicit launch parameters, not a later admin pricing power.

Every payable mint/expansion requires exact `msg.value == mintPrice()`. After NFT delivery, it
forwards the collection's full ETH balance to the immutable treasury using a checked call, in the
same transaction. Rejected NFT delivery or treasury payment reverts all ownership, proof, occupancy,
mask and fee changes. There is no refund ledger or deferred payout. Both payable entry points are
protected by OpenZeppelin ReentrancyGuard. `receive()` and `fallback()` always revert, including on
zero-value calls.

The zero-balance guarantee is **at completion of every successful mint/expand**. ETH exists
transiently during execution. EVM forced transfers can credit any address without running its code;
no contract can prevent that. Such ETH is forwarded to the same Safe on the next successful paid
operation. If the Safe forces ETH back during payment, the transaction reverts. There is no separate
sweep and no claim that an idle collection cannot receive forced ETH.

Both collections implement ERC-2981 with a fixed **200 bps** receiver of the treasury. OpenZeppelin
`Math.mulDiv` calculates `floor(salePrice * 200 / 10000)` without overflow, including at uint256 max.
The result equals `salePrice / 50`. Royalties are a marketplace signal, not an enforced transfer tax.
Both return the exact licence string:

```text
CC BY-NC 4.0; commercial licensing on application
```

## Paper commitments and corrections

A paper root becomes mintable only after the collection owner has **registered** it. This is what
"one token per unique *verified* paper Merkle root" means on chain:

1. The owner calls `registerPaper(to, p, packURI, correctionsURI)` with the payload it verified for
   root `p.merkle`. The contract stores one word,
   `registeredMint[p.merkle] = keccak256(abi.encode(to, p, keccak256(packURI), keccak256(correctionsURI)))`
   (also returned by the pure helper `mintCommitment`), and emits `PaperRegistered`.
2. Anyone may then call the ABI's `mint(to, tokenId, p, packURI, correctionsURI)` and pay the price.
   The payload is still supplied by the minter's wallet from the pack, as the ABI requires, but mint
   accepts only the registered one: an unregistered root reverts `PaperNotRegistered`, and any other
   recipient, proof field, pack URI or initial corrections URI reverts `RegistrationMismatch`.

So a published root cannot be pre-minted, and copying a pending mint from the mempool can only pay
for the registered recipient's token with the registered record. Until the root is minted the owner
may replace the registration (call `registerPaper` again) or withdraw it (`unregisterPaper`); after
mint both revert `DuplicateMerkle` and the commitment stays readable as the record of what was
verified. Registration uses built-in keccak256 only: no signature scheme, no server key, no oracle.

The only token ID accepted is `uint256(keccak256(abi.encodePacked(p.merkle)))`, hashing the 32 raw
bytes, not a hexadecimal text representation. Each merkle root can mint once; there is no
burn/remint route. All five Proof fields and the pack URI remain immutable after mint, for the owner
too. `proofOf`, `packURI`, `tokenURI`, and `correctionsURI` reject nonexistent tokens. `tokenURI`
returns the original pack URI.

`setCorrectionsURI(tokenId, uri)` belongs exclusively to the collection owner, initially the Safe;
an NFT holder or ERC-721 operator has no such authority. It changes only the separate corrections
pointer and emits ERC-4906 `MetadataUpdate(tokenId)`. Empty corrections can clear the pointer. A
client should read `correctionsURI` when it processes this event; the original pack is not rewritten.

The ABI supplies no verifier/signature/proof-witness method, so the contract does not itself check
Lean output, a Mainnet audit transaction or a paper's contents. Merkle, Lean and audit hashes, theorem
count, axiom class and URIs (zero values included) are commitments whose truth rests on the owner's
review before it registers them: **the owner is the verifier of record**, and a mistaken or malicious
registration that is then minted is permanent. The pinned ABI's `mint` has no authorisation input, so
this gate is an addition to it, made because without one the first payer of any published root fixed
that paper's only token, proof fields and pack URI forever. Fully permissionless first-come minting
is therefore not available in this build.

## Tiles, masks and accounts

`tileId18` is a uint64 in `[0, 732433546689075)`, with a permanent `occupied(tileId18)` flag. Supply
cannot exceed that count. Token ID is **uint256(tileId18) + 1**: tile zero works and token/parent ID
zero unambiguously means no parent. There is no ERC-721 token with ID zero and no burn.

The ABI does not define how `parentId` and a caller-supplied mask should establish real edges. This
implementation treats `parentId` as tile lineage: **direct mint requires `parentId == 0` and
`mask6 == 1`**. Bit zero is the reserved bundled slot. Preclaimed expansion bits and fabricated
parent links are rejected. An expansion is the only way to create a child with a nonzero parent.

`expand(parentTokenId, slot, childTile18)` requires the current holder (not even an approved operator),
an unfilled slot in 1..5, an unoccupied in-range child, and a matching edge from the configured
resolver. It sets one parent bit, records `childAt`, and mints a child with mask 1 to that
holder. The child goes to the caller without an ERC-721 receiver callback, so a holder contract that
has no `onERC721Received` (a vault, a Safe without a fallback handler, a delegated EOA) can expand
like any other holder; root `mint`, whose recipient is a third party, keeps the receiver check.
Children may later expand independently. Occupancy and parent links persist through transfers.
No slot can be cleared or reused. Consequently each parent has at most five expansions and its
mask is always at most `0x3f` with popcount at most six.

Bit zero reserves the bundled relation; the ABI supplies neither its neighbour ID nor a rule for
minting a second bundled token. No extra token or geographic relation is fabricated for this bit.
Neighbour slot orientation, seams and missing boundary edges are the canonical resolver's job.
Integer closeness is never used as production adjacency. Test tables/trees are explicitly synthetic.

`account(tokenId)` asks the canonical ERC-6551 registry at
`0x000000006551c19487814612e58FE06813775758` for the address using the installed account implementation,
**salt bytes32(0)**, `block.chainid`, this collection's address and token ID. Zero is the intentional
ERC-6551 salt, not a missing configuration value. Prediction requires an existing token, a configured
implementation with unchanged runtime code, and registry code present. It does not create, initialize
or fund an account. Account creation is a separate permissionless registry operation. The collections
themselves contain no delegatecall/proxy; ERC-6551 accounts created separately use the standard proxy
format required by that standard.

## Ownership and holder flags

Both collections use OpenZeppelin Ownable2Step. The current owner proposes a successor; only that
successor can accept. Proposing zero cancels a pending handover. Ownership renunciation is disabled
to avoid permanently stranding corrections and configuration. Ownership transfer moves administrative
authority but never redirects the treasury, changes prices or modifies existing proofs.

The ABI also mentions consent/governance flags without defining their setters. `consent` and
`governance` default false; only the current holder can set them with `setConsent`/`setGovernance`.
They have no voting or financial powers. Every successful transfer, including a self-transfer,
clears both, emitting `HolderFlagsUpdated` and `MetadataUpdate` if a flag was set. Approved operators
can perform ordinary ERC-721 transfers but cannot grant flags or expand.

## After launch

These calls must be submitted by the owner (or its explicitly accepted successor), on Sepolia, after
independent review. They take no ETH. No requester reply/key is required for this build.

**Per paper, for as long as the collection is in use:** `EinPaperProofNFT.registerPaper(to, p,
packURI, correctionsURI)` once the House has verified that paper's pack. `to` is the wallet the
edition belongs to (the author's), `p` and the URIs come from the Stage-4 pack. Until then `mint` for
that root reverts `PaperNotRegistered`. Check the emitted commitment against
`mintCommitment(to, p, packURI, correctionsURI)` before telling the author to mint;
`unregisterPaper(merkle)` or a second `registerPaper` corrects a mistake while the root is unminted.

**Once per collection:**

| Setter | What to install and where it comes from | Behaviour until installation |
| --- | --- | --- |
| `EinTileBaseV2.setNeighbourResolver(address)` | A reviewed implementation of `IEinNeighbourResolver.neighbour(uint64,uint8)` from the EIN/CASPr maintainers, defining the canonical L=18 encoding, oriented slots, bundled direction, seams and boundary rules. | `expand` reverts `NeighboursNotConfigured`; root mint/transfer remain usable. |
| `EinTileBaseV2.setAccountImplementation(address)` | A deployed Sepolia ERC-6551 account implementation reviewed against the maintainers' actual Mainnet PSTAccount version, execution and ownership interfaces. | `account` reverts `AccountNotConfigured`; mint/transfer/expansion do not depend on it. |

Each setter is **owner-only, write-once**, rejects zero/no-code addresses, emits the installed address
and code hash, and permanently pins both. These are immutable-after-configuration storage settings,
not Solidity `immutable` variables, as permitted by the assignment's missing-value guidance. Even a
subsequent owner cannot replace them. The respective feature checks code presence/hash on every use.

A code hash does not prove semantic correctness or prevent a dependency from using mutable storage,
proxies, or another external authority. Install audited immutable implementations, not mutable test
fixtures or upgradeable adapters. The resolver must return `(false, ...)` for missing edges and exactly
one canonical child for a valid slot; any mismatch, failure or out-of-range/occupied result is rejected.
This adapter introduces a documented dependency on the Safe's one-time selection; there is no claim
that the missing CASPr specification has been derived or independently verified here.

The deployment operator must independently verify the installed PSTAccount's interfaces and
ownership semantics. The canonical registry runtime in the local tests was matched to its Mainnet
deployment, **not** to a live Sepolia PSTAccount. Owners remain responsible for the truth of every
registered paper, corrections accuracy, pack availability, reviewed dependency selection and
two-step handovers.

## Owner and treasury account

The brief calls `0x293a101C65A367263141E0F354f1c6fCD190CEf3` the House Safe, and it is used exactly
as given for both constructor arguments. What that address is on chain, read on 2026-12-29 with
`eth_getCode` (public endpoints: `https://ethereum-sepolia-rpc.publicnode.com` for Sepolia):

- **Sepolia (11155111): no contract code.** It is an externally owned account there, not a Safe
  contract. Every owner power (paper registration, `setCorrectionsURI`, the two write-once tile
  settings, `transferOwnership`) and all mint proceeds and royalties therefore rest on **one key**,
  not a multisig threshold.
- **Ethereum Mainnet: an EIP-7702 delegation designator** (`0xef0100` followed by the delegate
  `0x5a7fc11397e9a8ad41bf10bf13f22b0a63f96f6d`), i.e. the same key with delegated code.
- The canonical ERC-6551 registry `0x000000006551c19487814612e58FE06813775758` has code on Sepolia.

Mint and expand work against an EOA treasury: the payment is a plain call and nothing is held. The
treasury is immutable, so if that key later delegates on Sepolia to code whose receive path reverts
or sends ETH back, every mint and expand reverts (`TreasuryPaymentFailed` / `UnexpectedBalance`)
until the delegation is changed. If multisig control is wanted, the owner can move the owner role to
a real Safe with the two-step `transferOwnership`/`acceptOwnership`; the treasury cannot be moved.

## Public release anchors

- IPFS: `ipfs://bafybeibjwqntehohgcngtvda5savmsi3pws5bjpdifdeq6k2zocnjvyr3e`
- einmesh: `ein://einh1_739b811be9a088d5d2f923b5d9d10c1d6c7dc06135ca4fdcc73493e95fabfcdc57a33d6c780994815f9e894ccdc52d9818457112e152b1281756ec85e9cb986d`
- atproto: `at://did:plc:7yfckuyrrhgqv5qz4eqofvni/place.ein.release/3n5tbeyexdc2s`
- merkle_sha256: `95c14c29f6497714372e28ad8b472e677919e0fb32d3257cd278a3be4c938c4e`

These are provenance anchors supplied by the brief, not deployment addresses or an on-chain
verification gate. Solidity source is MIT-licensed; the NFT licence string is independently fixed
to the exact requested CC BY-NC text. Vendored libraries retain their upstream licences.


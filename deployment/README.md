# Sepolia deployment handoff

Status: **source prepared; network deployment and explorer verification pending**.
No wallet was read, no transaction signed/broadcast, and no deployment or explorer receipt is claimed.
The assignment assigns those actions to IMD's later verified deployment service. The worker does not
create `launch.json`, call a factory, or manufacture an address/transaction hash.

Deploy exactly these two applications, in this order if an order is needed:

| Contract | Source | owner_ | treasury_ | price_ (wei) | Deployment value |
| --- | --- | --- | --- | --- | --- |
| EinPaperProofNFT | src/EinPaperProofNFT.sol | 0x293a101C65A367263141E0F354f1c6fCD190CEf3 | 0x293a101C65A367263141E0F354f1c6fCD190CEf3 | 5000000000000000 | 0 |
| EinTileBaseV2 | src/EinTileBaseV2.sol | 0x293a101C65A367263141E0F354f1c6fCD190CEf3 | 0x293a101C65A367263141E0F354f1c6fCD190CEf3 | 5000000000000000 | 0 |

Chain ID: **11155111**. Each constructor is three static ABI words. `DeploymentInputs` provides
the exact `abi.encode` argument bytes; it is a library of constants, not a broadcast script. The
factory rehearsal tests deploy both in one call on an otherwise empty local Sepolia chain ID,
confirm explicit Safe ownership, zero initial supply/balance, size limits, nonpayable constructors,
and absence of reachable DELEGATECALL, CALLCODE and SELFDESTRUCT in application runtime.

Compiler: solc **0.8.26**, optimizer enabled with **200 runs**, **Cancun** EVM, no via-IR,
`bytecode_hash = "none"`. Use the unchanged root Foundry configuration for building and verification.
There are no external library link placeholders. Do not deploy test fixtures, the abstract base,
interfaces, helper factories, or an ERC-20 token.

The service should check code and Safe control on the actual Sepolia network, deploy with zero ETH,
and confirm `owner`, `treasury`, `mintPrice`, names/symbols, zero supply, the exact licence and
royaltyInfo at 0 and uint256 max. Runtime bytes must match the build after immutable substitution.
Both account implementation and neighbour resolver should initially be unconfigured, and no paper
root is registered; the owner registers papers and installs the two settings later as described
under **After launch** in the main README. The owner/treasury address had no contract code on
Sepolia when read on 2026-12-29 (an EOA, not a Safe contract); see "Owner and treasury account" there.

For each deployed contract, the network handoff must retain the actual chain ID, contract address,
deployment transaction hash, successful receipt/block hash, constructor arguments, compiled source
and settings, deployed-code match, and explorer verification result/URL. For a factory deployment,
the receipt's `contractAddress` may be null; resolve the actual application addresses from the
factory's deployment events and verify their code. Do not treat a local CREATE2 test as a Sepolia
deployment receipt. Do not publish account addresses based on an uninstalled implementation.

After broadcast, source verification can use the equivalent of:

```text
forge verify-contract <actual deployed address> src/EinPaperProofNFT.sol:EinPaperProofNFT \
  --chain-id 11155111 --compiler-version v0.8.26+commit.8a97fa7a \
  --constructor-args <actual encoded constructor arguments> --watch

forge verify-contract <actual deployed address> src/EinTileBaseV2.sol:EinTileBaseV2 \
  --chain-id 11155111 --compiler-version v0.8.26+commit.8a97fa7a \
  --constructor-args <actual encoded constructor arguments> --watch
```

Angle-bracket fields describe data the deployer produces, not guessed configuration or executable
worker commands. Explorer credentials and verification status belong to the deployment service.
The source licence and runtime compiler settings must match this repository. Verification alone
does not certify the external geography or account implementation.


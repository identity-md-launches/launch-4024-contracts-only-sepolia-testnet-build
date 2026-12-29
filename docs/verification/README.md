# Recorded local verification

Completed 2026-12-29 with Foundry **1.9.0** and Solidity **0.8.26+commit.8a97fa7a**.
These are local build/test records, not deployment receipts or an independent audit.

| Check | Recorded result | Evidence |
| --- | --- | --- |
| Clean optimized build | Passed; 57 files compiled | [build.log](build.log) |
| Full optimized suite | **76 passed, 0 failed, 0 skipped** across 9 suites | [tests.log](tests.log) |
| Fuzzing | 15 properties, 1,024 cases each, required seed | [tests.log](tests.log) |
| Stateful verification | Five invariants; 256 campaigns, 32,768 calls, **0 unexpected reverts** | [tests.log](tests.log) |
| Coverage | All application lines and functions covered; details below | [coverage.log](coverage.log), [coverage.lcov](coverage.lcov) |
| Formatting | `forge fmt --check` exited 0; empty output is expected | [format.log](format.log) |
| Source integrity | Pinned ABI byte-exact; compiled interface declares the same ABI; all 50 vendored files equal their upstream tags with whitespace removed (39 are stored in forge fmt layout, 11 byte-identical) | [integrity.log](integrity.log) |

These records were regenerated from the committed tree after the revision that added paper
registration and the receiver-check-free expansion. The verifier's own run additionally includes its
protected launch suites, which are not part of this repository, so its totals are higher.

The 76-test count comprises 60 unit tests, 15 fuzz-property functions, and Foundry 1.9.0's single
grouped stateful campaign result containing five invariant assertions. Both expected rejection
attempts and successful operations are counted in the handler call distribution. Inapplicable
actions can return without mutating; the suite is seeded with actual successful mints/expansion.

| Application source | Lines | Statements | Branches | Functions |
| --- | --- | --- | --- | --- |
| EinPaperProofNFT.sol | 53/53 | 54/54 | 8/8 | 14/14 |
| EinTileBaseV2.sol | 77/77 | 95/95 | 20/20 | 14/14 |
| EinNonCustodial721.sol | 53/53 | 48/49 | 10/11 | 18/18 |

LCOV does not record the base's zero-treasury revert branch as covered.
`test_constructorRejectsZeroOwnerOrTreasury` explicitly expects this error for both concrete
collections and passes. The aggregate report also includes unused test-handler code because the
coverage run excludes the stateful suite; it should not be mistaken for application-only coverage.
Coverage disables optimizer/via-IR; the separate full suite uses the actual optimized deployment build.

Optimized runtime sizes are **8,950 bytes** for EinPaperProofNFT and **9,708 bytes** for EinTileBaseV2.
Initcode sizes before the 96-byte constructor arguments are 9,997 and 10,757 bytes respectively.
Both are below EIP-170/EIP-3860 limits. Neither artifact contains external library link references.
The factory rehearsal independently checks runtime sizes/opcodes and explicit Safe ownership.

Reproduction commands used, from the repository root:

```sh
FOUNDRY_FUZZ_SEED=0x6909fc02a2ce8a1daa98346850885a7b983d6ed231f1a87898bc594c9e3aaacc \
  forge coverage --report summary --report lcov \
  --report-file docs/verification/coverage.lcov --no-match-contract EinInvariantsTest
forge clean
forge build --sizes
FOUNDRY_FUZZ_SEED=0x6909fc02a2ce8a1daa98346850885a7b983d6ed231f1a87898bc594c9e3aaacc \
  forge test -vv
forge fmt --check
python3 script/check_sources.py
```

The build log retains three intentional Foundry lint warnings about the guarded ETH call, the strict
zero-balance postcondition and the deliberate `_mint` to the caller in expansion; [the review](../SECURITY.md) explains them and identifies their adversarial
tests. No Slither, Mythril, live fork campaign, live PSTAccount verification or Sepolia transaction
was run. The optional extended profile is supplied for future campaigns but is not claimed here.

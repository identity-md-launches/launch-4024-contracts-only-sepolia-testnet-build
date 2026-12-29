// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { EinTest, TableNeighbours, AccountCodeFixture } from "../helpers/Fixtures.sol";
import { CanonicalRegistry } from "../helpers/CanonicalRegistry.sol";
import { EinPaperProofNFT } from "../../src/EinPaperProofNFT.sol";
import { EinTileBaseV2 } from "../../src/EinTileBaseV2.sol";
import { EinNonCustodial721 } from "../../src/base/EinNonCustodial721.sol";
import { IEinPaperProofNFT } from "../../src/interfaces/IEin.sol";

contract PropertiesTest is EinTest {
    function testFuzz_paperPayloadAndURIsAreImmutable(
        bytes32 merkle,
        bytes32 lean,
        bytes32 imdTx,
        uint32 theorems,
        uint8 axiomClass,
        string memory pack,
        string memory corrections
    ) public {
        IEinPaperProofNFT.Proof memory p = IEinPaperProofNFT.Proof(merkle, lean, imdTx, theorems, axiomClass);
        uint256 id = paperId(merkle);
        registerPaper(alice, p, pack, corrections);
        vm.prank(alice);
        paper.mint{ value: PRICE }(alice, id, p, pack, corrections);
        assertEq(paper.ownerOf(id), alice);
        assertEq(paper.packURI(id), pack);
        assertEq(paper.tokenURI(id), pack);
        assertEq(paper.correctionsURI(id), corrections);
        assertProof(paper.proofOf(id), p);
        vm.prank(SAFE);
        paper.setCorrectionsURI(id, "updated");
        vm.prank(alice);
        paper.transferFrom(alice, bob, id);
        assertProof(paper.proofOf(id), p);
        assertEq(paper.packURI(id), pack);
        assertEq(paper.correctionsURI(id), "updated");
        assertEq(address(paper).balance, 0);
        assertEq(SAFE.balance, PRICE);
    }

    function testFuzz_wrongPaperIdAlwaysReverts(bytes32 merkle, uint256 wrong) public {
        uint256 expected = paperId(merkle);
        vm.assume(wrong != expected);
        vm.expectRevert(abi.encodeWithSelector(EinPaperProofNFT.TokenIdMismatch.selector, expected, wrong));
        vm.prank(alice);
        paper.mint{ value: PRICE }(alice, wrong, proof(merkle), "", "");
        assertEq(paper.totalSupply(), 0);
        assertFalse(paper.merkleMinted(merkle));
    }

    function testFuzz_duplicateMerkleAlwaysReverts(bytes32 merkle, bytes32 alteredLean) public {
        uint256 id = mintPaper(alice, merkle);
        IEinPaperProofNFT.Proof memory p = proof(merkle);
        p.lean = alteredLean;
        vm.prank(alice);
        paper.transferFrom(alice, bob, id);
        vm.expectRevert(abi.encodeWithSelector(EinPaperProofNFT.DuplicateMerkle.selector, merkle));
        vm.prank(bob);
        paper.mint{ value: PRICE }(alice, id, p, "other", "other");
        assertEq(paper.totalSupply(), 1);
        assertProof(paper.proofOf(id), proof(merkle));
        assertEq(SAFE.balance, PRICE);
    }

    function testFuzz_royaltiesAcrossFullUint256Range(uint256 salePrice, uint256 tokenId) public view {
        (address pReceiver, uint256 pAmount) = paper.royaltyInfo(tokenId, salePrice);
        (address tReceiver, uint256 tAmount) = tiles.royaltyInfo(tokenId, salePrice);
        assertEq(pReceiver, SAFE);
        assertEq(tReceiver, SAFE);
        // Independent arithmetic reference: 200/10000 reduces exactly to 1/50.
        assertEq(pAmount, salePrice / 50);
        assertEq(tAmount, salePrice / 50);
        assertLe(pAmount, salePrice);
        assertLe(tAmount, salePrice);
    }

    function testFuzz_fullUint64TileRange(uint64 tileId18) public {
        if (tileId18 >= LIMIT) {
            vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.TileOutOfRange.selector, tileId18));
            vm.prank(alice);
            tiles.mint{ value: PRICE }(alice, tileId18, 0, 1);
            assertEq(tiles.totalSupply(), 0);
            assertEq(SAFE.balance, 0);
        } else {
            uint256 id = mintTile(alice, tileId18);
            assertEq(id, uint256(tileId18) + 1);
            assertTrue(tiles.occupied(tileId18));
            (uint64 stored, uint256 parent, uint8 mask) = tiles.tile(id);
            assertEq(stored, tileId18);
            assertEq(parent, 0);
            assertEq(mask, 1);
            vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.TileOccupied.selector, tileId18));
            vm.prank(bob);
            tiles.mint{ value: PRICE }(bob, tileId18, 0, 1);
            assertEq(tiles.totalSupply(), 1);
            assertEq(SAFE.balance, PRICE);
        }
        assertEq(address(tiles).balance, 0);
    }

    function testFuzz_expansionFullUint64Range(uint64 childTile18) public {
        uint64 parentTile = childTile18 == LIMIT - 1 ? 0 : LIMIT - 1;
        uint256 parent = mintTile(alice, parentTile);
        TableNeighbours table = installTable();
        table.set(parentTile, 1, true, childTile18);
        if (childTile18 >= LIMIT) {
            vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.TileOutOfRange.selector, childTile18));
            vm.prank(alice);
            tiles.expand{ value: PRICE }(parent, 1, childTile18);
            assertEq(tiles.totalSupply(), 1);
            assertEq(tiles.childAt(parent, 1), 0);
        } else {
            vm.prank(alice);
            tiles.expand{ value: PRICE }(parent, 1, childTile18);
            assertEq(tiles.totalSupply(), 2);
            assertTrue(tiles.occupied(childTile18));
            assertEq(tiles.childAt(parent, 1), uint256(childTile18) + 1);
        }
        assertEq(address(tiles).balance, 0);
    }

    function testFuzz_initialMaskCannotPreclaimExpansionSlots(uint8 mask) public {
        if (mask != 1) {
            vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.InvalidInitialMask.selector, mask));
            vm.prank(alice);
            tiles.mint{ value: PRICE }(alice, 100, 0, mask);
            assertEq(tiles.totalSupply(), 0);
        } else {
            mintTile(alice, 100);
            assertEq(tiles.totalSupply(), 1);
        }
    }

    function testFuzz_slotRange(uint8 slot) public {
        uint256 parent = mintTile(alice, 100);
        TableNeighbours table = installTable();
        table.set(100, slot, true, 201);
        if (slot == 0 || slot > 5) {
            vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.InvalidSlot.selector, slot));
            vm.prank(alice);
            tiles.expand{ value: PRICE }(parent, slot, 201);
            assertEq(tiles.totalSupply(), 1);
        } else {
            vm.prank(alice);
            tiles.expand{ value: PRICE }(parent, slot, 201);
            assertEq(tiles.totalSupply(), 2);
            (,, uint8 mask) = tiles.tile(parent);
            assertEq(mask, 1 | (uint256(1) << slot));
            assertEq(popcount(mask), 2);
        }
    }

    function testFuzz_allExpansionOrdersStayWithinSixBits(uint256 ordering) public {
        uint256 parent = mintTile(alice, 100);
        TableNeighbours table = installTable();
        uint8[5] memory slots = [uint8(1), 2, 3, 4, 5];
        for (uint256 i; i < 5; ++i) {
            uint256 index = i + ((ordering >> (i * 8)) % (5 - i));
            (slots[i], slots[index]) = (slots[index], slots[i]);
        }
        for (uint256 i; i < 5; ++i) {
            uint8 slot = slots[i];
            uint64 child = 200 + slot;
            table.set(100, slot, true, child);
            vm.prank(alice);
            tiles.expand{ value: PRICE }(parent, slot, child);
            (,, uint8 mask) = tiles.tile(parent);
            assertEq(popcount(mask), i + 2);
            assertLe(mask, 63);
            vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.SlotTaken.selector, parent, slot));
            vm.prank(alice);
            tiles.expand{ value: PRICE }(parent, slot, 300 + slot);
        }
        assertEq(tiles.totalSupply(), 6);
        assertEq(SAFE.balance, 6 * PRICE);
        assertEq(address(tiles).balance, 0);
    }

    function testFuzz_wrongPriceIsAtomic(uint128 value) public {
        vm.assume(value != PRICE);
        vm.deal(alice, uint256(value) + PRICE);
        uint256 parent = mintTile(alice, 100);
        bytes memory reason =
            abi.encodeWithSelector(EinNonCustodial721.IncorrectPayment.selector, PRICE, uint256(value));
        bytes32 root = keccak256("bad payment");
        vm.expectRevert(reason);
        vm.prank(alice);
        paper.mint{ value: value }(alice, paperId(root), proof(root), "", "");
        vm.expectRevert(reason);
        vm.prank(alice);
        tiles.mint{ value: value }(alice, 101, 0, 1);
        vm.expectRevert(reason);
        vm.prank(alice);
        tiles.expand{ value: value }(parent, 1, 201);
        assertEq(paper.totalSupply(), 0);
        assertEq(tiles.totalSupply(), 1);
        assertEq(SAFE.balance, PRICE);
        assertEq(alice.balance, value);
        assertEq(address(paper).balance, 0);
        assertEq(address(tiles).balance, 0);
    }

    function testFuzz_nonNeighbourCannotConsumeSlot(uint64 correct, uint64 wrong, uint8 slotSeed) public {
        correct = uint64(bound(correct, 1, LIMIT - 1));
        wrong = uint64(bound(wrong, 1, LIMIT - 1));
        vm.assume(correct != wrong);
        uint8 slot = uint8(bound(slotSeed, 1, 5));
        TableNeighbours table = installTable();
        table.set(0, slot, true, correct);
        uint256 parent = mintTile(alice, 0);
        vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.NotNeighbour.selector, uint64(0), slot, wrong));
        vm.prank(alice);
        tiles.expand{ value: PRICE }(parent, slot, wrong);
        (,, uint8 mask) = tiles.tile(parent);
        assertEq(mask, 1);
        assertEq(tiles.childAt(parent, slot), 0);
        assertFalse(tiles.occupied(wrong));
        vm.prank(alice);
        tiles.expand{ value: PRICE }(parent, slot, correct);
        assertEq(tiles.totalSupply(), 2);
    }

    function testFuzz_forcedBalanceDoesNotLeaveDustAfterSuccess(uint128 forced) public {
        vm.deal(address(paper), forced);
        vm.deal(address(tiles), forced);
        mintPaper(alice, keccak256("dust"));
        mintTile(alice, 0);
        assertEq(address(paper).balance, 0);
        assertEq(address(tiles).balance, 0);
        assertEq(SAFE.balance, 2 * (PRICE + uint256(forced)));
    }

    function testFuzz_canonicalAccountPrediction(uint64 tileSeed, uint64 chainId) public {
        vm.chainId(chainId);
        AccountCodeFixture implementation = new AccountCodeFixture();
        vm.prank(SAFE);
        tiles.setAccountImplementation(address(implementation));
        address registry = tiles.ERC6551_REGISTRY();
        vm.etch(registry, CanonicalRegistry.runtime());
        uint256 id = mintTile(alice, uint64(bound(tileSeed, 0, LIMIT - 1)));
        assertEq(
            tiles.account(id),
            CanonicalRegistry.predict(registry, address(implementation), chainId, address(tiles), id)
        );
    }

    function testFuzz_unknownSelectorsNeverReceiveFunds(bytes memory suffix, uint128 amount) public {
        vm.deal(address(this), amount);
        bytes memory data = bytes.concat(hex"deadbeef", suffix);
        (bool success, bytes memory reason) = address(paper).call{ value: amount }(data);
        assertFalse(success);
        assertEq(reason, abi.encodeWithSelector(EinNonCustodial721.DirectPaymentRejected.selector));
        (success, reason) = address(tiles).call{ value: amount }(data);
        assertFalse(success);
        assertEq(reason, abi.encodeWithSelector(EinNonCustodial721.DirectPaymentRejected.selector));
        assertEq(address(paper).balance, 0);
        assertEq(address(tiles).balance, 0);
    }
}

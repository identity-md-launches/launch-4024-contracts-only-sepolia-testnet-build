// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {
    EinTest,
    TableNeighbours,
    RejectEther,
    HookReceiver,
    HookTreasury,
    InjectingTreasury
} from "../helpers/Fixtures.sol";
import { EinPaperProofNFT } from "../../src/EinPaperProofNFT.sol";
import { EinTileBaseV2 } from "../../src/EinTileBaseV2.sol";
import { EinNonCustodial721 } from "../../src/base/EinNonCustodial721.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract PaymentsTest is EinTest {
    bytes32 private constant ROOT = keccak256("payment proof");

    function test_exactPaymentRequiredForPaperRootTileAndExpansion() public {
        TableNeighbours table = installTable();
        table.set(100, 1, true, 201);
        uint256 parent = mintTile(alice, 100);
        uint256[3] memory wrong = [uint256(0), PRICE - 1, PRICE + 1];
        for (uint256 i; i < wrong.length; ++i) {
            bytes memory reason =
                abi.encodeWithSelector(EinNonCustodial721.IncorrectPayment.selector, PRICE, wrong[i]);
            vm.expectRevert(reason);
            vm.prank(alice);
            paper.mint{ value: wrong[i] }(alice, paperId(ROOT), proof(ROOT), "pack", "");
            vm.expectRevert(reason);
            vm.prank(alice);
            tiles.mint{ value: wrong[i] }(alice, 50, 0, 1);
            vm.expectRevert(reason);
            vm.prank(alice);
            tiles.expand{ value: wrong[i] }(parent, 1, 201);
        }
        assertEq(SAFE.balance, PRICE);
        assertEq(paper.totalSupply(), 0);
        assertEq(tiles.totalSupply(), 1);
        assertEq(address(paper).balance, 0);
        assertEq(address(tiles).balance, 0);
        vm.prank(alice);
        tiles.expand{ value: PRICE }(parent, 1, 201);
        mintPaper(alice, ROOT);
        assertEq(SAFE.balance, 3 * PRICE);
    }

    function test_rejectingTreasuryRollsBackPaperAndTileMints() public {
        RejectEther reject = new RejectEther();
        paper = new EinPaperProofNFT(SAFE, address(reject), PRICE);
        tiles = new EinTileBaseV2(SAFE, address(reject), PRICE);
        registerPaper(alice, proof(ROOT), "pack", "");
        vm.expectRevert(EinNonCustodial721.TreasuryPaymentFailed.selector);
        vm.prank(alice);
        paper.mint{ value: PRICE }(alice, paperId(ROOT), proof(ROOT), "pack", "");
        vm.expectRevert(EinNonCustodial721.TreasuryPaymentFailed.selector);
        vm.prank(alice);
        tiles.mint{ value: PRICE }(alice, 100, 0, 1);
        assertFalse(paper.merkleMinted(ROOT));
        assertFalse(tiles.occupied(100));
        assertEq(paper.totalSupply(), 0);
        assertEq(tiles.totalSupply(), 0);
        assertEq(address(paper).balance, 0);
        assertEq(address(tiles).balance, 0);
        assertEq(alice.balance, 100 ether);
        assertEq(address(reject).balance, 0);
    }

    function test_rejectingTreasuryRollsBackExpansionIncludingMaskAndChild() public {
        HookTreasury treasury = new HookTreasury();
        tiles = new EinTileBaseV2(SAFE, address(treasury), PRICE);
        TableNeighbours table = installTable();
        table.set(100, 1, true, 201);
        uint256 parent = mintTile(alice, 100);
        treasury.configure(address(0), "", 0, true);
        vm.expectRevert(EinNonCustodial721.TreasuryPaymentFailed.selector);
        vm.prank(alice);
        tiles.expand{ value: PRICE }(parent, 1, 201);
        assertEq(tiles.totalSupply(), 1);
        assertFalse(tiles.occupied(201));
        assertEq(tiles.childAt(parent, 1), 0);
        (,, uint8 mask) = tiles.tile(parent);
        assertEq(mask, 1);
        assertEq(address(treasury).balance, PRICE);
        assertEq(address(tiles).balance, 0);
        treasury.configure(address(0), "", 0, false);
        vm.prank(alice);
        tiles.expand{ value: PRICE }(parent, 1, 201);
        assertEq(tiles.totalSupply(), 2);
        assertEq(address(treasury).balance, 2 * PRICE);
    }

    function test_forcedETHIsForwardedAtNextMintOrExpansionWithoutAdminSweep() public {
        vm.deal(address(paper), 17);
        mintPaper(alice, ROOT);
        assertEq(address(paper).balance, 0);
        assertEq(SAFE.balance, PRICE + 17);
        vm.deal(address(tiles), 23);
        uint256 parent = mintTile(alice, 100);
        assertEq(address(tiles).balance, 0);
        assertEq(SAFE.balance, 2 * PRICE + 40);
        TableNeighbours table = installTable();
        table.set(100, 1, true, 201);
        vm.deal(address(tiles), 29);
        vm.prank(alice);
        tiles.expand{ value: PRICE }(parent, 1, 201);
        assertEq(address(tiles).balance, 0);
        assertEq(SAFE.balance, 3 * PRICE + 69);
    }

    function test_treasuryReinjectingETHMakesEntireMintRevert() public {
        InjectingTreasury treasury = new InjectingTreasury();
        paper = new EinPaperProofNFT(SAFE, address(treasury), PRICE);
        registerPaper(alice, proof(ROOT), "pack", "");
        tiles = new EinTileBaseV2(SAFE, address(treasury), PRICE);
        address sender = makeAddr("test-only forced ETH sender");
        treasury.configure(sender);
        // PUSH20 collection; SELFDESTRUCT. Only this test fixture has the force-send opcode.
        // Unlike vm.deal inside a callback, its balance effects participate in transaction rollback.
        vm.etch(sender, bytes.concat(hex"73", bytes20(address(paper)), hex"ff"));
        vm.deal(sender, 1);
        vm.expectRevert(EinNonCustodial721.UnexpectedBalance.selector);
        vm.prank(alice);
        paper.mint{ value: PRICE }(alice, paperId(ROOT), proof(ROOT), "pack", "");
        assertEq(sender.balance, 1);
        vm.etch(sender, bytes.concat(hex"73", bytes20(address(tiles)), hex"ff"));
        vm.expectRevert(EinNonCustodial721.UnexpectedBalance.selector);
        vm.prank(alice);
        tiles.mint{ value: PRICE }(alice, 100, 0, 1);
        assertEq(paper.totalSupply(), 0);
        assertEq(tiles.totalSupply(), 0);
        assertEq(address(paper).balance, 0);
        assertEq(address(tiles).balance, 0);
    }

    function test_receiverCannotReenterPaperMint() public {
        HookReceiver receiver = new HookReceiver();
        bytes32 nextRoot = keccak256("reentry");
        receiver.configure(
            address(paper),
            abi.encodeCall(paper.mint, (alice, paperId(nextRoot), proof(nextRoot), "", "")),
            PRICE
        );
        vm.deal(address(receiver), PRICE);
        mintPaper(address(receiver), ROOT);
        assertFalse(receiver.success());
        assertEq(
            receiver.result(), abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuardReentrantCall.selector)
        );
        assertFalse(paper.merkleMinted(nextRoot));
        assertEq(paper.totalSupply(), 1);
        assertEq(SAFE.balance, PRICE);
        assertEq(address(receiver).balance, PRICE);
        assertEq(address(paper).balance, 0);
    }

    function test_receiverCannotReenterTileMintOrExpansion() public {
        HookReceiver receiver = new HookReceiver();
        TableNeighbours table = installTable();
        table.set(100, 1, true, 201);
        receiver.configure(address(tiles), abi.encodeCall(tiles.expand, (101, 1, 201)), PRICE);
        vm.deal(address(receiver), 3 * PRICE);
        mintTile(address(receiver), 100);
        assertFalse(receiver.success());
        assertEq(
            receiver.result(), abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuardReentrantCall.selector)
        );
        receiver.configure(address(tiles), abi.encodeCall(tiles.mint, (alice, 300, 0, 1)), PRICE);
        vm.prank(address(receiver));
        tiles.expand{ value: PRICE }(101, 1, 201);
        // Expansion delivers the child to the caller without a receiver callback: nothing to re-enter.
        assertEq(receiver.calls(), 1);
        assertEq(tiles.ownerOf(202), address(receiver));
        assertFalse(tiles.occupied(300));
        assertEq(tiles.totalSupply(), 2);
        assertEq(address(tiles).balance, 0);
        assertEq(SAFE.balance, 2 * PRICE);
    }

    function test_treasuryCannotReenterPaperMint() public {
        HookTreasury treasury = new HookTreasury();
        paper = new EinPaperProofNFT(SAFE, address(treasury), PRICE);
        bytes32 nextRoot = keccak256("treasury reentry");
        treasury.configure(
            address(paper),
            abi.encodeCall(paper.mint, (alice, paperId(nextRoot), proof(nextRoot), "", "")),
            PRICE,
            false
        );
        mintPaper(alice, ROOT);
        assertFalse(treasury.success());
        assertEq(
            treasury.result(), abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuardReentrantCall.selector)
        );
        assertEq(paper.totalSupply(), 1);
        assertFalse(paper.merkleMinted(nextRoot));
        assertEq(treasury.calls(), 1);
        assertEq(address(treasury).balance, PRICE);
        assertEq(address(paper).balance, 0);
    }

    function test_treasuryCannotReenterTileMintOrExpansion() public {
        HookTreasury treasury = new HookTreasury();
        tiles = new EinTileBaseV2(SAFE, address(treasury), PRICE);
        TableNeighbours table = installTable();
        table.set(100, 1, true, 201);
        treasury.configure(address(tiles), abi.encodeCall(tiles.mint, (alice, 300, 0, 1)), PRICE, false);
        uint256 parent = mintTile(alice, 100);
        assertFalse(treasury.success());
        assertEq(
            treasury.result(), abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuardReentrantCall.selector)
        );
        treasury.configure(address(tiles), abi.encodeCall(tiles.expand, (parent, 1, 201)), PRICE, false);
        vm.prank(alice);
        tiles.expand{ value: PRICE }(parent, 1, 201);
        assertFalse(treasury.success());
        assertEq(
            treasury.result(), abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuardReentrantCall.selector)
        );
        assertEq(tiles.totalSupply(), 2);
        assertFalse(tiles.occupied(300));
        assertEq(address(treasury).balance, 2 * PRICE);
        assertEq(address(tiles).balance, 0);
    }

    function test_zeroPriceTileMintAndExpansionHoldNoETH() public {
        tiles = new EinTileBaseV2(SAFE, SAFE, 0);
        TableNeighbours table = installTable();
        table.set(100, 1, true, 201);
        tiles.mint(alice, 100, 0, 1);
        vm.prank(alice);
        tiles.expand(101, 1, 201);
        assertEq(tiles.totalSupply(), 2);
        assertEq(address(tiles).balance, 0);
        assertEq(SAFE.balance, 0);
    }
}

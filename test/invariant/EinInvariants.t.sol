// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { EinTest, TreeNeighbours, AccountCodeFixture } from "../helpers/Fixtures.sol";
import { CanonicalRegistry } from "../helpers/CanonicalRegistry.sol";
import { EinHandler } from "./EinHandler.sol";
import { IEinPaperProofNFT } from "../../src/interfaces/IEin.sol";

contract EinInvariantsTest is EinTest {
    EinHandler private handler;
    address private resolver;
    address private implementation;

    function setUp() public override {
        super.setUp();
        vm.chainId(11_155_111);
        resolver = address(new TreeNeighbours());
        implementation = address(new AccountCodeFixture());
        vm.startPrank(SAFE);
        tiles.setNeighbourResolver(resolver);
        tiles.setAccountImplementation(implementation);
        vm.stopPrank();
        vm.etch(tiles.ERC6551_REGISTRY(), CanonicalRegistry.runtime());
        handler = new EinHandler(paper, tiles, SAFE);
        // Ensure every campaign begins with nonempty paper/tile sets and one verified fixture expansion.
        handler.mintPaper(0, 0);
        handler.mintTile(0, 0);
        handler.expand(0, 0);

        bytes4[] memory selectors = new bytes4[](14);
        selectors[0] = handler.mintPaper.selector;
        selectors[1] = handler.mintTile.selector;
        selectors[2] = handler.expand.selector;
        selectors[3] = handler.transferPaper.selector;
        selectors[4] = handler.transferTile.selector;
        selectors[5] = handler.flags.selector;
        selectors[6] = handler.corrections.selector;
        selectors[7] = handler.forceThenMint.selector;
        selectors[8] = handler.rejectInvalidMutation.selector;
        selectors[9] = handler.rejectETH.selector;
        selectors[10] = handler.rejectNonNeighbour.selector;
        selectors[11] = handler.rejectTakenSlot.selector;
        selectors[12] = handler.probeRoyalty.selector;
        selectors[13] = handler.rejectUnverifiedPaper.selector;
        targetSelector(FuzzSelector({ addr: address(handler), selectors: selectors }));
        targetContract(address(handler));
    }

    function invariant_noCustodyAndExactFeeConservation() public view {
        assertEq(address(paper).balance, 0);
        assertEq(address(tiles).balance, 0);
        assertEq(SAFE.balance, handler.paidOperations() * PRICE + handler.forcedWei());
        assertEq(paper.totalSupply(), handler.paperCount());
        assertEq(tiles.totalSupply(), handler.tileCount());
        assertLe(tiles.totalSupply(), LIMIT);
    }

    function invariant_paperIdentityProofAndPackNeverChange() public view {
        uint256 length = handler.paperCount();
        for (uint256 i; i < length; ++i) {
            uint256 id = handler.paperAt(i);
            (bytes32 proofHash, bytes32 packHash, bytes32 correctionsHash, address holder, uint8 flags) =
                handler.paperModel(id);
            IEinPaperProofNFT.Proof memory p = paper.proofOf(id);
            assertEq(id, uint256(keccak256(abi.encodePacked(p.merkle))));
            assertTrue(paper.merkleMinted(p.merkle));
            // Every token records exactly the payload the owner registered for its root.
            assertTrue(handler.registeredModel(id) != bytes32(0));
            assertEq(paper.registeredMint(p.merkle), handler.registeredModel(id));
            assertEq(keccak256(abi.encode(p)), proofHash);
            assertEq(keccak256(bytes(paper.packURI(id))), packHash);
            assertEq(keccak256(bytes(paper.tokenURI(id))), packHash);
            assertEq(keccak256(bytes(paper.correctionsURI(id))), correctionsHash);
            assertEq(paper.ownerOf(id), holder);
            assertEq(paper.consent(id), flags & 1 != 0);
            assertEq(paper.governance(id), flags & 2 != 0);
        }
    }

    function invariant_tilesRemainUniqueBoundedAndSixSlotted() public view {
        uint256 length = handler.tileCount();
        for (uint256 i; i < length; ++i) {
            uint256 id = handler.tileAt(i);
            (uint64 expectedTile, uint256 expectedParent, uint8 expectedMask, address holder, uint8 flags) =
                handler.tileModel(id);
            (uint64 tileId18, uint256 parent, uint8 mask) = tiles.tile(id);
            assertEq(tileId18, expectedTile);
            assertEq(parent, expectedParent);
            assertEq(mask, expectedMask);
            assertLt(tileId18, LIMIT);
            assertEq(id, uint256(tileId18) + 1);
            assertTrue(tiles.occupied(tileId18));
            assertLe(mask, 63);
            assertEq(mask & 1, 1);
            assertLe(popcount(mask), 6);
            assertEq(tiles.ownerOf(id), holder);
            assertEq(tiles.consent(id), flags & 1 != 0);
            assertEq(tiles.governance(id), flags & 2 != 0);
            uint256 children;
            for (uint8 slot = 1; slot <= 5; ++slot) {
                uint256 child = tiles.childAt(id, slot);
                assertEq(child, handler.childModel(id, slot));
                if (mask & uint8(1 << slot) != 0) {
                    ++children;
                    assertGt(child, 0);
                    (uint64 childTile, uint256 childParent,) = tiles.tile(child);
                    assertEq(childParent, id);
                    // Independent reference for the TEST tree, not a claim about CASPr geography.
                    assertEq(childTile, uint256(tileId18) * 6 + slot + 1);
                } else {
                    assertEq(child, 0);
                }
            }
            assertEq(children + 1, popcount(mask));
        }
    }

    function invariant_accountsRemainBoundThroughTransfers() public view {
        uint256 length = handler.tileCount();
        for (uint256 i; i < length; ++i) {
            uint256 id = handler.tileAt(i);
            assertEq(tiles.account(id), handler.accountModel(id));
        }
    }

    function invariant_economicsConfigurationAndRoyaltiesRemainFixed() public view {
        assertEq(paper.owner(), SAFE);
        assertEq(tiles.owner(), SAFE);
        assertEq(paper.treasury(), SAFE);
        assertEq(tiles.treasury(), SAFE);
        assertEq(paper.mintPrice(), PRICE);
        assertEq(tiles.mintPrice(), PRICE);
        assertEq(tiles.accountImplementation(), implementation);
        assertEq(tiles.neighbourResolver(), resolver);
        assertEq(tiles.accountImplementationCodehash(), implementation.codehash);
        assertEq(tiles.neighbourResolverCodehash(), resolver.codehash);
        uint256[3] memory prices = [uint256(0), type(uint256).max, handler.lastSalePrice()];
        for (uint256 i; i < prices.length; ++i) {
            (address receiver, uint256 amount) = paper.royaltyInfo(0, prices[i]);
            assertEq(receiver, SAFE);
            assertEq(amount, prices[i] / 50);
            (receiver, amount) = tiles.royaltyInfo(0, prices[i]);
            assertEq(receiver, SAFE);
            assertEq(amount, prices[i] / 50);
        }
    }

    function afterInvariant() public view {
        assertGt(handler.paperCount(), 0);
        assertGt(handler.tileCount(), 1);
        assertGt(handler.expansions(), 0);
        assertGt(handler.paidOperations(), 2);
    }
}

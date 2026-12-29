// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { EinTest, TableNeighbours, BrokenNeighbours, RejectNFT } from "../helpers/Fixtures.sol";
import { EinTileBaseV2 } from "../../src/EinTileBaseV2.sol";
import { EinNonCustodial721 } from "../../src/base/EinNonCustodial721.sol";
import { IEinTileBaseV2 } from "../../src/interfaces/IEin.sol";
import { IERC721Errors } from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import { stdStorage, StdStorage } from "forge-std/StdStorage.sol";

contract TilesTest is EinTest {
    using stdStorage for StdStorage;

    function test_supplyCounterBoundaryRejectsMintAndRollsBackExpansion() public {
        TableNeighbours table = installTable();
        table.set(100, 1, true, 201);
        uint256 parent = mintTile(alice, 100);
        // Reach the distant arithmetic boundary without executing 732 trillion mints. This fixture
        // deliberately does not model a naturally reachable full occupancy map; uniqueness is tested separately.
        stdstore.target(address(tiles)).sig(tiles.totalSupply.selector).checked_write(LIMIT);
        vm.expectRevert(EinTileBaseV2.SupplyCapReached.selector);
        vm.prank(alice);
        tiles.mint{ value: PRICE }(alice, 200, 0, 1);
        vm.expectRevert(EinTileBaseV2.SupplyCapReached.selector);
        vm.prank(alice);
        tiles.expand{ value: PRICE }(parent, 1, 201);
        assertFalse(tiles.occupied(200));
        assertFalse(tiles.occupied(201));
        assertEq(tiles.totalSupply(), LIMIT);
        assertEq(tiles.childAt(parent, 1), 0);
        (,, uint8 mask) = tiles.tile(parent);
        assertEq(mask, 1);
        assertEq(SAFE.balance, PRICE);
        assertEq(address(tiles).balance, 0);
    }

    function test_initialStateAndEndpoints() public {
        assertEq(tiles.name(), "EIN Tile Base v2");
        assertEq(tiles.symbol(), "EINTB");
        assertEq(tiles.totalSupply(), 0);
        assertEq(tiles.MAX_TILE_SUPPLY(), LIMIT);
        assertEq(tiles.mintPrice(), PRICE);
        assertEq(tiles.treasury(), SAFE);
        assertEq(tiles.owner(), SAFE);
        assertEq(tiles.accountImplementation(), address(0));
        assertEq(tiles.neighbourResolver(), address(0));
        vm.prank(alice);
        IEinTileBaseV2(address(tiles)).mint{ value: PRICE }(alice, 0, 0, 1);
        mintTile(bob, LIMIT - 1);
        assertEq(tiles.ownerOf(1), alice);
        assertEq(tiles.ownerOf(LIMIT), bob);
        assertEq(tiles.totalSupply(), 2);
        assertTrue(tiles.occupied(0));
        assertTrue(tiles.occupied(LIMIT - 1));
        (uint64 tileId, uint256 parentId, uint8 mask6) = tiles.tile(1);
        assertEq(tileId, 0);
        assertEq(parentId, 0);
        assertEq(mask6, 1);
        assertEq(tiles.tokenURI(1), "");
        assertEq(SAFE.balance, 2 * PRICE);
        assertEq(address(tiles).balance, 0);
    }

    function test_upperBoundAndUint64MaxRevert() public {
        uint64[2] memory bad = [LIMIT, type(uint64).max];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.TileOutOfRange.selector, bad[i]));
            vm.prank(alice);
            tiles.mint{ value: PRICE }(alice, bad[i], 0, 1);
            assertFalse(tiles.occupied(bad[i]));
        }
        assertEq(tiles.totalSupply(), 0);
        assertEq(SAFE.balance, 0);
    }

    function test_occupancySurvivesTransferAndCannotBeBypassedWithNewParent() public {
        uint256 id = mintTile(alice, 10);
        vm.prank(alice);
        tiles.transferFrom(alice, bob, id);
        vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.TileOccupied.selector, uint64(10)));
        vm.prank(alice);
        tiles.mint{ value: PRICE }(alice, 10, 0, 1);
        vm.expectRevert(EinTileBaseV2.ParentRequiresExpansion.selector);
        vm.prank(alice);
        tiles.mint{ value: PRICE }(alice, 20, id, 1);
        assertEq(tiles.ownerOf(id), bob);
        assertEq(tiles.totalSupply(), 1);
    }

    function test_allInvalidInitialMasksRevert() public {
        for (uint256 i; i <= type(uint8).max; ++i) {
            if (i == 1) continue;
            vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.InvalidInitialMask.selector, uint8(i)));
            vm.prank(alice);
            tiles.mint{ value: PRICE }(alice, 10, 0, uint8(i));
        }
        assertEq(tiles.totalSupply(), 0);
    }

    function test_fiveExpansionsSetExactlySixBitsAndPreserveParentLinks() public {
        TableNeighbours table = installTable();
        uint256 parent = mintTile(alice, 100);
        for (uint8 slot = 1; slot <= 5; ++slot) {
            uint64 child = 200 + slot;
            table.set(100, slot, true, child);
            vm.expectEmit(false, false, false, true, address(tiles));
            emit MetadataUpdate(parent);
            vm.prank(alice);
            tiles.expand{ value: PRICE }(parent, slot, child);
            (, uint256 childParent, uint8 childMask) = tiles.tile(uint256(child) + 1);
            assertEq(childParent, parent);
            assertEq(childMask, 1);
            assertEq(tiles.childAt(parent, slot), uint256(child) + 1);
            assertEq(tiles.ownerOf(uint256(child) + 1), alice);
            assertTrue(tiles.occupied(child));
            (,, uint8 mask) = tiles.tile(parent);
            assertEq(mask, (uint256(1) << (slot + 1)) - 1);
            assertEq(popcount(mask), slot + 1);
            assertEq(address(tiles).balance, 0);
        }
        assertEq(tiles.totalSupply(), 6);
        assertEq(SAFE.balance, 6 * PRICE);
        for (uint8 slot = 1; slot <= 5; ++slot) {
            vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.SlotTaken.selector, parent, slot));
            vm.prank(alice);
            tiles.expand{ value: PRICE }(parent, slot, 300 + slot);
        }
        vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.InvalidSlot.selector, uint8(6)));
        vm.prank(alice);
        tiles.expand{ value: PRICE }(parent, 6, 400);
        assertEq(tiles.totalSupply(), 6);
    }

    function test_slotZeroAndEverySlotAboveFiveRevert() public {
        uint256 id = mintTile(alice, 100);
        for (uint256 i; i <= type(uint8).max; ++i) {
            if (i > 0 && i <= 5) continue;
            vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.InvalidSlot.selector, uint8(i)));
            vm.prank(alice);
            tiles.expand{ value: PRICE }(id, uint8(i), 200);
        }
        (,, uint8 mask) = tiles.tile(id);
        assertEq(mask, 1);
        assertEq(tiles.totalSupply(), 1);
    }

    function test_onlyCurrentHolderCanExpandNotOwnerNorApprovedOperator() public {
        TableNeighbours table = installTable();
        table.set(100, 1, true, 201);
        uint256 id = mintTile(alice, 100);
        vm.startPrank(alice);
        tiles.approve(operator, id);
        tiles.setApprovalForAll(bob, true);
        vm.stopPrank();
        address[3] memory unauthorized = [operator, bob, SAFE];
        for (uint256 i; i < unauthorized.length; ++i) {
            vm.deal(unauthorized[i], 1 ether);
            vm.expectRevert(
                abi.encodeWithSelector(EinNonCustodial721.NotTokenHolder.selector, id, unauthorized[i])
            );
            vm.prank(unauthorized[i]);
            tiles.expand{ value: PRICE }(id, 1, 201);
        }
        vm.prank(alice);
        tiles.transferFrom(alice, bob, id);
        vm.expectRevert(abi.encodeWithSelector(EinNonCustodial721.NotTokenHolder.selector, id, alice));
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 1, 201);
        vm.prank(bob);
        tiles.expand{ value: PRICE }(id, 1, 201);
        assertEq(tiles.ownerOf(202), bob);
    }

    function test_expansionWaitsForConfiguredGeography() public {
        uint256 id = mintTile(alice, 100);
        vm.expectRevert(EinTileBaseV2.NeighboursNotConfigured.selector);
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 1, 201);
        assertEq(tiles.totalSupply(), 1);
        (,, uint8 mask) = tiles.tile(id);
        assertEq(mask, 1);
        assertFalse(tiles.occupied(201));
        TableNeighbours table = installTable();
        table.set(100, 1, true, 201);
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 1, 201);
        assertEq(tiles.totalSupply(), 2);
    }

    function test_nonNeighbourWrongSlotAndMissingBoundaryEdgeRevert() public {
        TableNeighbours table = installTable();
        table.set(100, 1, true, 201);
        table.set(100, 2, false, 202);
        uint256 id = mintTile(alice, 100);
        vm.expectRevert(
            abi.encodeWithSelector(EinTileBaseV2.NotNeighbour.selector, uint64(100), uint8(1), uint64(202))
        );
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 1, 202);
        vm.expectRevert(
            abi.encodeWithSelector(EinTileBaseV2.NotNeighbour.selector, uint64(100), uint8(2), uint64(201))
        );
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 2, 201);
        vm.expectRevert(
            abi.encodeWithSelector(EinTileBaseV2.NotNeighbour.selector, uint64(100), uint8(2), uint64(202))
        );
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 2, 202);
        assertEq(tiles.totalSupply(), 1);
        assertEq(tiles.childAt(id, 1), 0);
        (,, uint8 mask) = tiles.tile(id);
        assertEq(mask, 1);
    }

    function test_occupiedOrOutOfRangeChildCannotExpandEvenIfResolverSaysYes() public {
        TableNeighbours table = installTable();
        uint256 id = mintTile(alice, 100);
        mintTile(bob, 201);
        table.set(100, 1, true, 201);
        vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.TileOccupied.selector, uint64(201)));
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 1, 201);
        table.set(100, 1, true, LIMIT);
        vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.TileOutOfRange.selector, LIMIT));
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 1, LIMIT);
        table.set(100, 1, true, 100);
        vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.TileOccupied.selector, uint64(100)));
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 1, 100);
        assertEq(tiles.totalSupply(), 2);
    }

    function test_differentParentCannotOccupySameChild() public {
        TableNeighbours table = installTable();
        uint256 first = mintTile(alice, 100);
        uint256 second = mintTile(bob, 110);
        table.set(100, 1, true, 201);
        table.set(110, 1, true, 201);
        vm.prank(alice);
        tiles.expand{ value: PRICE }(first, 1, 201);
        vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.TileOccupied.selector, uint64(201)));
        vm.prank(bob);
        tiles.expand{ value: PRICE }(second, 1, 201);
        assertEq(tiles.childAt(second, 1), 0);
        (,, uint8 mask) = tiles.tile(second);
        assertEq(mask, 1);
    }

    function test_resolverFailureIsAtomic() public {
        BrokenNeighbours broken = new BrokenNeighbours();
        vm.prank(SAFE);
        tiles.setNeighbourResolver(address(broken));
        uint256 id = mintTile(alice, 100);
        vm.expectRevert(EinTileBaseV2.NeighbourQueryFailed.selector);
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 1, 201);
        assertFalse(tiles.occupied(201));
        assertEq(tiles.totalSupply(), 1);
        assertEq(SAFE.balance, PRICE);
    }

    function test_holderContractWithoutReceiverHookCanExpand() public {
        TableNeighbours table = installTable();
        table.set(100, 1, true, 201);
        table.set(100, 2, true, 202);
        uint256 id = mintTile(alice, 100);
        // An ordinary transfer may move a tile to a contract with no (or a refusing) ERC-721 receiver
        // hook. That contract is then the current holder and must still be able to expand.
        address[2] memory holders = [address(new RejectNFT()), makeAddr("code without receiver hook")];
        vm.etch(holders[1], hex"00");
        address current = alice;
        for (uint256 i; i < holders.length; ++i) {
            vm.prank(current);
            tiles.transferFrom(current, holders[i], id);
            current = holders[i];
            vm.deal(current, PRICE);
            uint8 slot = uint8(i + 1);
            vm.prank(current);
            tiles.expand{ value: PRICE }(id, slot, uint64(201 + i));
            assertEq(tiles.ownerOf(202 + i), current);
            assertEq(tiles.childAt(id, slot), 202 + i);
            assertEq(current.balance, 0);
        }
        (,, uint8 mask) = tiles.tile(id);
        assertEq(mask, 7);
        assertEq(tiles.totalSupply(), 3);
        assertTrue(tiles.occupied(201));
        assertTrue(tiles.occupied(202));
        assertEq(SAFE.balance, 3 * PRICE);
        assertEq(address(tiles).balance, 0);
        // The root mint names a third-party recipient and keeps its receiver check.
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, holders[0]));
        vm.prank(alice);
        tiles.mint{ value: PRICE }(holders[0], 300, 0, 1);
    }

    function test_mintToZeroOrRejectingReceiverRollsBackOccupancy() public {
        RejectNFT holder = new RejectNFT();
        address[2] memory bad = [address(0), address(holder)];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, bad[i]));
            vm.prank(alice);
            tiles.mint{ value: PRICE }(bad[i], 100, 0, 1);
            assertFalse(tiles.occupied(100));
        }
        assertEq(tiles.totalSupply(), 0);
        assertEq(SAFE.balance, 0);
    }

    function test_nonexistentTileAndExpansionRevert() public {
        bytes memory missing = abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 1);
        vm.expectRevert(missing);
        tiles.tile(1);
        vm.expectRevert(missing);
        tiles.account(1);
        vm.expectRevert(missing);
        tiles.tokenURI(1);
        vm.expectRevert(missing);
        vm.prank(alice);
        tiles.expand{ value: PRICE }(1, 1, 201);
    }
}

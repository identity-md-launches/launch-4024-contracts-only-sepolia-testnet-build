// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { stdStorage, StdStorage } from "forge-std/Test.sol";
import { AcceptanceBase, Universe } from "./AcceptanceBase.sol";
import { EinTileBaseV2 } from "../../src/EinTileBaseV2.sol";
import { EinNonCustodial721 } from "../../src/base/EinNonCustodial721.sol";

/// @dev Installed at the canonical registry address: its answer depends on every argument and the order.
contract EchoRegistry {
    function account(address implementation, bytes32 salt, uint256 chainId, address nft, uint256 tokenId)
        external
        pure
        returns (address)
    {
        return address(uint160(uint256(keccak256(abi.encode(implementation, salt, chainId, nft, tokenId)))));
    }
}

contract GarbageResolver {
    bytes private _answer;

    constructor(bytes memory answer) {
        _answer = answer;
    }

    fallback(bytes calldata) external returns (bytes memory) {
        return _answer;
    }
}

contract FailingResolver {
    bool private immutable _burnsAllGas;

    constructor(bool burnsAllGas) {
        _burnsAllGas = burnsAllGas;
    }

    function neighbour(uint64, uint8) external view returns (bool, uint64) {
        if (_burnsAllGas) {
            while (true) { }
        }
        revert("no geography");
    }
}

contract TileAcceptanceTest is AcceptanceBase {
    using stdStorage for StdStorage;

    /// @dev 2^64 + 5 is not tile 5 and slot 257 is not slot 1: overwide words revert, never truncate.
    function test_overwideTileAndSlotWordsAreRefusedNotTruncated() public {
        useUniverse();
        uint256 id = mintTile(alice, 0);
        bytes4 mintSelector = tiles.mint.selector;
        bytes4 expandSelector = tiles.expand.selector;
        bytes[5] memory calls = [
            abi.encodeWithSelector(mintSelector, alice, uint256(5) + (1 << 64), 0, 1),
            abi.encodeWithSelector(mintSelector, alice, 5, 0, 257),
            abi.encodeWithSelector(expandSelector, id, 257, 1),
            abi.encodeWithSelector(expandSelector, id, 1, uint256(1) + (1 << 64)),
            abi.encodeWithSelector(expandSelector, id + (1 << 64), 1, 1)
        ];
        for (uint256 i; i < calls.length; ++i) {
            vm.prank(alice);
            (bool ok,) = address(tiles).call{ value: PRICE }(calls[i]);
            assertFalse(ok, "overwide word accepted");
        }
        assertEq(tiles.totalSupply(), 1);
        vm.startPrank(alice);
        tiles.mint{ value: PRICE }(alice, 5, 0, 1);
        tiles.expand{ value: PRICE }(id, 1, 1);
        vm.stopPrank();
    }

    function test_firstAndLastTileAndFirstBeyond() public {
        assertEq(mintTile(bob, 0), 1);
        uint256 last = mintTile(bob, LIMIT - 1);
        assertEq(last, LIMIT);
        assertEq(tiles.ownerOf(last), bob);
        uint64[4] memory outside = [LIMIT, LIMIT + 1, 1 << 63, type(uint64).max];
        for (uint256 i; i < outside.length; ++i) {
            vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.TileOutOfRange.selector, outside[i]));
            vm.prank(alice);
            tiles.mint{ value: PRICE }(bob, outside[i], 0, 1);
            assertFalse(tiles.occupied(outside[i]));
        }
    }

    function test_supplyCapIsTheTileCountAndCannotBePassed() public {
        assertEq(tiles.MAX_TILE_SUPPLY(), LIMIT);
        stdstore.target(address(tiles)).sig("totalSupply()").checked_write(uint256(LIMIT) - 1);
        mintTile(bob, 3);
        assertEq(tiles.totalSupply(), LIMIT);
        vm.expectRevert(EinTileBaseV2.SupplyCapReached.selector);
        vm.prank(alice);
        tiles.mint{ value: PRICE }(bob, 4, 0, 1);
        assertFalse(tiles.occupied(4));
    }

    /// @dev Five expansions fill the mask. Then every slot value is refused, whatever child is offered.
    function test_afterFiveExpansionsNoSlotValueWorks() public {
        useUniverse();
        uint256 id = mintTile(alice, 0);
        for (uint8 slot = 1; slot <= 5; ++slot) {
            (, uint64 child) = Universe.edge(0, slot);
            vm.prank(alice);
            tiles.expand{ value: PRICE }(id, slot, child);
        }
        for (uint256 slot; slot < 256; ++slot) {
            (, uint64 child) = Universe.edge(0, uint8(slot));
            vm.expectRevert(
                slot >= 1 && slot <= 5
                    ? abi.encodeWithSelector(EinTileBaseV2.SlotTaken.selector, id, uint8(slot))
                    : abi.encodeWithSelector(EinTileBaseV2.InvalidSlot.selector, uint8(slot))
            );
            vm.prank(alice);
            tiles.expand{ value: PRICE }(id, uint8(slot), child);
        }
        (,, uint8 mask) = tiles.tile(id);
        assertEq(mask, 63);
        assertEq(tiles.totalSupply(), 6);
        assertEq(tiles.balanceOf(alice), 6);
        assertEq(SAFE.balance, 6 * PRICE);
    }

    /// @dev Adjacency is a relation both ways, so a child can be offered its own parent, or a tile itself.
    function test_childCannotClaimItsParentOrItself() public {
        useUniverse();
        uint256 id = mintTile(alice, 0);
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 5, LIMIT - 16);
        // In the fixture slot 5 is its own inverse: the far tile's slot-5 neighbour is tile 0.
        uint256 far = uint256(LIMIT) - 15;
        vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.TileOccupied.selector, uint64(0)));
        vm.prank(alice);
        tiles.expand{ value: PRICE }(far, 5, 0);
        vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.TileOccupied.selector, uint64(0)));
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 1, 0);
        (, uint256 parent, uint8 mask) = tiles.tile(far);
        assertEq(parent, id);
        assertEq(mask, 1);
    }

    /// @dev A tile minted by a stranger on the neighbouring place blocks the slot but never corrupts it.
    function test_strangersRootOnTheNeighbourLeavesTheSlotOpenAndUnpaid() public {
        useUniverse();
        uint256 id = mintTile(alice, 0);
        mintTile(bob, 1);
        uint256 paid = SAFE.balance;
        vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.TileOccupied.selector, uint64(1)));
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 1, 1);
        (,, uint8 mask) = tiles.tile(id);
        assertEq(mask, 1);
        assertEq(tiles.childAt(id, 1), 0);
        assertEq(SAFE.balance, paid);
        (, uint256 parent,) = tiles.tile(2);
        assertEq(parent, 0);
    }

    function test_expansionRightsMoveWithTheTokenAndLeaveTheSeller() public {
        useUniverse();
        uint256 id = mintTile(alice, 0);
        vm.startPrank(alice);
        tiles.approve(bob, id);
        tiles.setApprovalForAll(bob, true);
        vm.stopPrank();
        vm.expectRevert(abi.encodeWithSelector(EinNonCustodial721.NotTokenHolder.selector, id, bob));
        vm.prank(bob);
        tiles.expand{ value: PRICE }(id, 1, 1);
        vm.prank(bob);
        tiles.transferFrom(alice, bob, id);
        vm.expectRevert(abi.encodeWithSelector(EinNonCustodial721.NotTokenHolder.selector, id, alice));
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 1, 1);
        vm.prank(bob);
        tiles.expand{ value: PRICE }(id, 1, 1);
        assertEq(tiles.ownerOf(2), bob);
    }

    /// @dev The child goes to a holder that already accepted a tile, so no receiver hook is demanded.
    function test_holderContractWithoutReceiverHookExpandsButCannotBeMintedTo() public {
        useUniverse();
        address vault = address(new EchoRegistry());
        vm.deal(vault, 1 ether);
        vm.prank(alice);
        (bool ok,) = address(tiles).call{ value: PRICE }(abi.encodeCall(tiles.mint, (vault, 0, 0, 1)));
        assertFalse(ok);
        uint256 id = mintTile(alice, 0);
        vm.prank(alice);
        tiles.transferFrom(alice, vault, id);
        vm.prank(vault);
        tiles.expand{ value: PRICE }(id, 1, 1);
        assertEq(tiles.ownerOf(2), vault);
        assertEq(address(tiles).balance, 0);
    }

    /// @dev No answer, a short one, a bool that is not 0/1, and a child above uint64 must all be refused.
    function test_malformedResolverAnswersNeverExpand() public {
        bytes[4] memory answers = [
            bytes(""),
            abi.encode(true),
            abi.encode(uint256(2), uint256(1)),
            abi.encode(true, uint256(1) + (1 << 64))
        ];
        for (uint256 i; i <= answers.length; ++i) {
            tiles = new EinTileBaseV2(SAFE, SAFE, PRICE);
            bytes memory answer = i < answers.length ? answers[i] : abi.encode(true, uint256(1));
            address resolver = address(new GarbageResolver(answer));
            vm.prank(SAFE);
            tiles.setNeighbourResolver(resolver);
            uint256 id = mintTile(alice, 0);
            vm.prank(alice);
            (bool ok,) = address(tiles).call{ value: PRICE }(abi.encodeCall(tiles.expand, (id, 1, 1)));
            // The last round is the control: the same fixture with a well-formed answer is accepted.
            assertEq(ok, i == answers.length);
            assertEq(tiles.occupied(1), ok);
            assertEq(address(tiles).balance, 0);
        }
    }

    /// @dev "No neighbour" wins even when the answer also names the very child that was asked for.
    function test_missingEdgeIsRefusedEvenIfItNamesTheChild() public {
        _refusedByResolver(
            address(new GarbageResolver(abi.encode(false, uint256(1)))),
            abi.encodeWithSelector(EinTileBaseV2.NotNeighbour.selector, uint64(0), uint8(1), uint64(1))
        );
    }

    /// @dev The caught failure must never read as consent, whether it is a revert or spent gas.
    function test_failedResolverCallIsNeverTreatedAsANeighbour() public {
        bytes memory failed = abi.encodeWithSelector(EinTileBaseV2.NeighbourQueryFailed.selector);
        _refusedByResolver(address(new FailingResolver(false)), failed);
        tiles = new EinTileBaseV2(SAFE, SAFE, PRICE);
        _refusedByResolver(address(new FailingResolver(true)), failed);
    }

    function _refusedByResolver(address resolver, bytes memory reason) private {
        vm.prank(SAFE);
        tiles.setNeighbourResolver(resolver);
        uint256 id = mintTile(alice, 0);
        uint256 paid = SAFE.balance;
        bytes memory data = abi.encodeCall(tiles.expand, (id, 1, 1));
        vm.prank(alice);
        (bool ok, bytes memory result) = address(tiles).call{ value: PRICE, gas: 5_000_000 }(data);
        assertFalse(ok);
        assertEq(result, reason);
        (,, uint8 mask) = tiles.tile(id);
        assertEq(mask, 1);
        assertFalse(tiles.occupied(1));
        assertEq(SAFE.balance, paid);
        assertEq(address(tiles).balance, 0);
    }

    function testFuzz_accountAsksTheCanonicalRegistryWithTheRightArguments(uint64 tileId18, uint64 chain)
        public
    {
        tileId18 = uint64(bound(tileId18, 0, LIMIT - 1));
        vm.chainId(bound(chain, 1, type(uint64).max - 1));
        address canonical = 0x000000006551c19487814612e58FE06813775758;
        vm.etch(canonical, address(new EchoRegistry()).code);
        address implementation = address(new EchoRegistry());
        vm.prank(SAFE);
        tiles.setAccountImplementation(implementation);
        uint256 id = mintTile(alice, tileId18);
        address expected = address(
            uint160(
                uint256(keccak256(abi.encode(implementation, bytes32(0), block.chainid, address(tiles), id)))
            )
        );
        assertEq(tiles.account(id), expected);
        vm.prank(alice);
        tiles.transferFrom(alice, bob, id);
        assertEq(tiles.account(id), expected, "the account belongs to the token, not its holder");
    }
}

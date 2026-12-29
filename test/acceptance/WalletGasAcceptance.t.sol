// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { AcceptanceBase, UniverseResolver, Universe } from "./AcceptanceBase.sol";
import { IEinNeighbourResolver } from "../../src/interfaces/IEinNeighbourResolver.sol";
import { EinPaperProofNFT } from "../../src/EinPaperProofNFT.sol";
import { EinTileBaseV2 } from "../../src/EinTileBaseV2.sol";
import { IERC721Receiver } from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";

/// @dev Real work, so the 63/64 rule matters: a starved inner call fails while its caller has gas left.
abstract contract Busy {
    uint256 public seen;

    function _work() internal view returns (uint256 sum) {
        for (uint256 i; i < 1500; ++i) {
            sum ^= uint256(keccak256(abi.encode(i, sum)));
        }
    }
}

contract BusyTreasury is Busy {
    event Banked(uint256 amount, uint256 work);

    receive() external payable {
        seen += msg.value;
        emit Banked(msg.value, _work());
    }
}

contract BusyResolver is Busy, IEinNeighbourResolver {
    function neighbour(uint64 tileId18, uint8 slot) external view returns (bool, uint64) {
        require(_work() != 0);
        return Universe.edge(tileId18, slot);
    }
}

contract BusyReceiver is Busy, IERC721Receiver {
    event Got(uint256 id, uint256 work);

    function onERC721Received(address, address, uint256 id, bytes calldata) external returns (bytes4) {
        ++seen;
        emit Got(id, _work());
        return IERC721Receiver.onERC721Received.selector;
    }
}

/// @notice The payable functions check the result of a call (treasury), of a callback (receiver) and of a
/// try/catch (resolver). At the lowest gas that passes, each must do what it does with gas to spare.
contract WalletGasAcceptanceTest is AcceptanceBase {
    bytes32 private constant ROOT = keccak256("gas root");
    address private busyTreasury;

    /// @dev The same collections, paying a treasury whose receive() uses several hundred thousand gas.
    function _busyCollections() private {
        busyTreasury = address(new BusyTreasury());
        paper = new EinPaperProofNFT(SAFE, busyTreasury, PRICE);
        tiles = new EinTileBaseV2(SAFE, busyTreasury, PRICE);
    }

    function test_paperMintAtWalletGas() public {
        register(bob, ROOT);
        assertSameAtWalletGas(alice, address(paper), PRICE, paperCall(bob, ROOT));
    }

    function test_paperMintWithBusyReceiverAndTreasuryAtWalletGas() public {
        _busyCollections();
        address receiver = address(new BusyReceiver());
        register(receiver, ROOT);
        assertSameAtWalletGas(alice, address(paper), PRICE, paperCall(receiver, ROOT));
    }

    function test_tileMintAtWalletGas() public {
        assertSameAtWalletGas(
            alice, address(tiles), PRICE, abi.encodeCall(tiles.mint, (bob, LIMIT - 1, 0, 1))
        );
    }

    function test_tileMintWithBusyReceiverAndTreasuryAtWalletGas() public {
        _busyCollections();
        address receiver = address(new BusyReceiver());
        assertSameAtWalletGas(alice, address(tiles), PRICE, abi.encodeCall(tiles.mint, (receiver, 7, 0, 1)));
    }

    function test_expandAtWalletGas() public {
        useUniverse();
        uint256 id = mintTile(alice, 0);
        assertSameAtWalletGas(alice, address(tiles), PRICE, abi.encodeCall(tiles.expand, (id, 1, 1)));
    }

    function test_expandWithBusyResolverAndTreasuryAtWalletGas() public {
        _busyCollections();
        address resolver = address(new BusyResolver());
        vm.prank(SAFE);
        tiles.setNeighbourResolver(resolver);
        uint256 id = mintTile(alice, 0);
        assertSameAtWalletGas(alice, address(tiles), PRICE, abi.encodeCall(tiles.expand, (id, 1, 1)));
    }

    function test_forcedBalanceIsStillForwardedAtWalletGas() public {
        _busyCollections();
        vm.deal(address(tiles), 3 ether);
        bytes memory data = abi.encodeCall(tiles.mint, (bob, 9, 0, 1));
        assertSameAtWalletGas(alice, address(tiles), PRICE, data);
    }

    function test_ownerAndHolderCallsAtWalletGas() public {
        register(bob, ROOT);
        assertSameAtWalletGas(SAFE, address(paper), abi.encodeCall(paper.unregisterPaper, (ROOT)));
        assertSameAtWalletGas(
            SAFE, address(paper), abi.encodeCall(paper.registerPaper, (alice, proofFor(ROOT), "a", "b"))
        );
        uint256 id = mintPaper(bob, keccak256("second"));
        assertSameAtWalletGas(
            SAFE, address(paper), abi.encodeCall(paper.setCorrectionsURI, (id, "ein://corrected"))
        );
        assertSameAtWalletGas(bob, address(paper), abi.encodeCall(paper.setConsent, (id, true)));
        vm.prank(bob);
        paper.setGovernance(id, true);
        assertSameAtWalletGas(bob, address(paper), abi.encodeCall(paper.transferFrom, (bob, alice, id)));
        address resolver = address(new UniverseResolver());
        assertSameAtWalletGas(SAFE, address(tiles), abi.encodeCall(tiles.setNeighbourResolver, (resolver)));
        assertSameAtWalletGas(
            SAFE, address(tiles), abi.encodeCall(tiles.setAccountImplementation, (resolver))
        );
    }

    /// @dev Not only at the estimate: at any limit an expansion is complete or did not happen.
    function testFuzz_expansionIsAllOrNothingAtAnyGasLimit(uint256 limit) public {
        _busyCollections();
        address resolver = address(new BusyResolver());
        vm.prank(SAFE);
        tiles.setNeighbourResolver(resolver);
        uint256 id = mintTile(alice, 0);
        limit = bound(limit, 30_000, 3_000_000);
        vm.prank(alice);
        (bool ok,) = address(tiles).call{ value: PRICE, gas: limit }(abi.encodeCall(tiles.expand, (id, 1, 1)));
        (,, uint8 mask) = tiles.tile(id);
        assertEq(address(tiles).balance, 0);
        assertEq(mask, ok ? 3 : 1);
        assertEq(tiles.occupied(1), ok);
        assertEq(tiles.childAt(id, 1), ok ? 2 : 0);
        assertEq(tiles.totalSupply(), ok ? 2 : 1);
        assertEq(busyTreasury.balance, ok ? 2 * PRICE : PRICE);
        assertEq(BusyTreasury(payable(busyTreasury)).seen(), busyTreasury.balance);
    }
}

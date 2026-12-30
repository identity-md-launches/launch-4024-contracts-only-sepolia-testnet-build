// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { WalletGas } from "./WalletGas.sol";
import { EinPaperProofNFT } from "../../src/EinPaperProofNFT.sol";
import { EinTileBaseV2 } from "../../src/EinTileBaseV2.sol";
import { IEinPaperProofNFT } from "../../src/interfaces/IEin.sol";
import { IEinNeighbourResolver } from "../../src/interfaces/IEinNeighbourResolver.sol";

/// @dev Both collections in one call, as a launch factory creates them in one transaction.
contract OneCallFactory {
    function deployBoth(address owner, address treasury, uint256 price)
        external
        returns (EinPaperProofNFT paper, EinTileBaseV2 tiles)
    {
        paper = new EinPaperProofNFT{ salt: bytes32(uint256(1)) }(owner, treasury, price);
        tiles = new EinTileBaseV2{ salt: bytes32(uint256(2)) }(owner, treasury, price);
    }
}

/// @dev Sends its whole value past receive()/fallback(), as any account can on chain.
contract ForceSend {
    constructor(address target) payable {
        selfdestruct(payable(target));
    }
}

/// @dev A treasury that can accept, refuse, or accept and push one wei back into the payer.
contract ModalTreasury {
    enum Mode {
        Accept,
        Refuse,
        PushBack
    }

    Mode public mode;
    uint256 public payments;

    function setMode(Mode mode_) external {
        mode = mode_;
    }

    receive() external payable {
        if (mode == Mode.Refuse) revert("treasury refuses");
        ++payments;
        if (mode == Mode.PushBack) new ForceSend{ value: 1 }(msg.sender);
    }
}

/// @dev Synthetic adjacency for tests, NOT CASPr geography: a 32-tile universe split between both ends of
/// the valid ID range, plus one edge that wrongly leads out of range.
library Universe {
    uint64 internal constant LIMIT = 732_433_546_689_075;
    uint256 internal constant SIZE = 32;

    function tileAt(uint256 index) internal pure returns (uint64) {
        index %= SIZE;
        return index < 16 ? uint64(index) : LIMIT - 32 + uint64(index);
    }

    function indexOf(uint64 tileId18) internal pure returns (bool known, uint256 index) {
        if (tileId18 < 16) return (true, tileId18);
        if (tileId18 >= LIMIT - 16 && tileId18 < LIMIT) return (true, uint256(tileId18) + 32 - LIMIT);
    }

    function edge(uint64 tileId18, uint8 slot) internal pure returns (bool, uint64) {
        (bool known, uint256 index) = indexOf(tileId18);
        if (!known || slot > 5) return (false, 0);
        if (index == 31 && slot == 5) return (true, LIMIT); // a resolver fault the collection must catch
        if (index == 30 && slot == 4) return (false, 0); // a boundary without a neighbour
        uint8[6] memory step = [31, 1, 2, 5, 11, 16];
        return (true, tileAt(index + step[slot]));
    }
}

contract UniverseResolver is IEinNeighbourResolver {
    function neighbour(uint64 tileId18, uint8 slot) external pure returns (bool, uint64) {
        return Universe.edge(tileId18, slot);
    }
}

abstract contract AcceptanceBase is WalletGas {
    uint256 internal constant PRICE = 0.005 ether;
    uint64 internal constant LIMIT = 732_433_546_689_075;
    address internal constant SAFE = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;
    address internal alice = makeAddr("acceptance-alice");
    address internal bob = makeAddr("acceptance-bob");
    EinPaperProofNFT internal paper;
    EinTileBaseV2 internal tiles;

    function setUp() public virtual {
        vm.chainId(11_155_111);
        vm.deal(alice, 1000 ether);
        vm.deal(bob, 1000 ether);
        vm.deal(SAFE, 0);
        (paper, tiles) = new OneCallFactory().deployBoth(SAFE, SAFE, PRICE);
    }

    function idOf(bytes32 merkle) internal pure returns (uint256) {
        return uint256(keccak256(abi.encodePacked(merkle)));
    }

    function proofFor(bytes32 merkle) internal pure returns (IEinPaperProofNFT.Proof memory) {
        return IEinPaperProofNFT.Proof(merkle, bytes32(uint256(1)), bytes32(uint256(2)), 3, 4);
    }

    function register(address to, bytes32 merkle) internal {
        address owner = paper.owner();
        vm.prank(owner);
        paper.registerPaper(to, proofFor(merkle), "ein://pack", "ein://errata");
    }

    function paperCall(address to, bytes32 merkle) internal view returns (bytes memory) {
        return abi.encodeCall(paper.mint, (to, idOf(merkle), proofFor(merkle), "ein://pack", "ein://errata"));
    }

    function mintPaper(address to, bytes32 merkle) internal returns (uint256 id) {
        register(to, merkle);
        id = idOf(merkle);
        vm.prank(alice);
        paper.mint{ value: PRICE }(to, id, proofFor(merkle), "ein://pack", "ein://errata");
    }

    function mintTile(address to, uint64 tileId18) internal returns (uint256) {
        vm.prank(alice);
        tiles.mint{ value: PRICE }(to, tileId18, 0, 1);
        return uint256(tileId18) + 1;
    }

    function useUniverse() internal {
        address resolver = address(new UniverseResolver());
        vm.prank(tiles.owner());
        tiles.setNeighbourResolver(resolver);
    }
}

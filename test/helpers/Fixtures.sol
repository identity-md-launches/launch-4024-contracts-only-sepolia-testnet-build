// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { IERC721Receiver } from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import { EinPaperProofNFT } from "../../src/EinPaperProofNFT.sol";
import { EinTileBaseV2 } from "../../src/EinTileBaseV2.sol";
import { IEinPaperProofNFT } from "../../src/interfaces/IEin.sol";
import { IEinNeighbourResolver } from "../../src/interfaces/IEinNeighbourResolver.sol";
import { DeploymentInputs } from "../../script/DeploymentInputs.sol";

abstract contract EinTest is Test {
    uint256 internal constant PRICE = 0.005 ether;
    uint64 internal constant LIMIT = 732_433_546_689_075;
    address internal constant SAFE = DeploymentInputs.HOUSE_SAFE;
    address internal alice;
    address internal bob;
    address internal operator;
    EinPaperProofNFT internal paper;
    EinTileBaseV2 internal tiles;

    event MetadataUpdate(uint256 _tokenId);

    function setUp() public virtual {
        alice = makeAddr("alice");
        bob = makeAddr("bob");
        operator = makeAddr("operator");
        vm.deal(alice, 100 ether);
        vm.deal(bob, 100 ether);
        vm.deal(operator, 100 ether);
        vm.deal(SAFE, 0);
        vm.deal(address(this), 100 ether);
        paper = new EinPaperProofNFT(SAFE, SAFE, PRICE);
        tiles = new EinTileBaseV2(SAFE, SAFE, PRICE);
    }

    function proof(bytes32 merkle) internal pure returns (IEinPaperProofNFT.Proof memory) {
        return IEinPaperProofNFT.Proof(merkle, keccak256("lean fixture"), keccak256("audit fixture"), 42, 0);
    }

    function paperId(bytes32 merkle) internal pure returns (uint256) {
        return uint256(keccak256(abi.encodePacked(merkle)));
    }

    /// @dev The collection owner (House Safe) verifies a paper by registering its exact mint payload.
    function registerPaper(
        address to,
        IEinPaperProofNFT.Proof memory p,
        string memory pack,
        string memory errata
    ) internal {
        address house = paper.owner();
        vm.prank(house);
        paper.registerPaper(to, p, pack, errata);
    }

    function commitment(
        address to,
        IEinPaperProofNFT.Proof memory p,
        string memory pack,
        string memory errata
    ) internal pure returns (bytes32) {
        return keccak256(abi.encode(to, p, keccak256(bytes(pack)), keccak256(bytes(errata))));
    }

    function mintPaper(address to, bytes32 merkle) internal returns (uint256 id) {
        id = paperId(merkle);
        registerPaper(to, proof(merkle), "ipfs://pack-fixture", "ipfs://errata-fixture");
        vm.prank(alice);
        paper.mint{ value: PRICE }(to, id, proof(merkle), "ipfs://pack-fixture", "ipfs://errata-fixture");
    }

    function mintTile(address to, uint64 tileId18) internal returns (uint256) {
        vm.prank(alice);
        tiles.mint{ value: PRICE }(to, tileId18, 0, 1);
        return uint256(tileId18) + 1;
    }

    function installTable() internal returns (TableNeighbours table) {
        table = new TableNeighbours();
        vm.prank(SAFE);
        tiles.setNeighbourResolver(address(table));
    }

    function assertProof(IEinPaperProofNFT.Proof memory actual, IEinPaperProofNFT.Proof memory expected)
        internal
        pure
    {
        assertEq(keccak256(abi.encode(actual)), keccak256(abi.encode(expected)), "proof changed");
    }

    function popcount(uint8 mask) internal pure returns (uint8 n) {
        for (uint256 i; i < 8; ++i) {
            n += (mask >> i) & 1;
        }
    }
}

/// @dev Test fixtures only: neither this table nor the tree below defines Earth/CASPr adjacency.
contract TableNeighbours is IEinNeighbourResolver {
    struct Edge {
        bool exists;
        uint64 child;
    }
    mapping(uint64 => mapping(uint8 => Edge)) private _edges;

    function set(uint64 parent, uint8 slot, bool exists, uint64 child) external {
        _edges[parent][slot] = Edge(exists, child);
    }

    function neighbour(uint64 parent, uint8 slot) external view returns (bool, uint64) {
        Edge memory e = _edges[parent][slot];
        return (e.exists, e.child);
    }
}

contract TreeNeighbours is IEinNeighbourResolver {
    function neighbour(uint64 parent, uint8 slot) external pure returns (bool, uint64) {
        uint256 child = uint256(parent) * 6 + slot + 1;
        bool exists = slot > 0 && slot < 6 && child < 732_433_546_689_075;
        return (exists, exists ? uint64(child) : uint64(0));
    }
}

contract BrokenNeighbours is IEinNeighbourResolver {
    function neighbour(uint64, uint8) external pure returns (bool, uint64) {
        revert("resolver unavailable");
    }
}

/// @dev Code-bearing address for registry prediction tests; NOT a PSTAccount implementation.
contract AccountCodeFixture {
    function fixture() external pure returns (bool) {
        return true;
    }
}

contract RejectEther {
    receive() external payable {
        revert("no ETH");
    }
}

contract RejectNFT is IERC721Receiver {
    function onERC721Received(address, address, uint256, bytes calldata) external pure returns (bytes4) {
        return bytes4(0);
    }
}

contract HookReceiver is IERC721Receiver {
    address public target;
    bytes public payload;
    uint256 public callValue;
    bool public success;
    bytes public result;
    uint256 public calls;

    function configure(address target_, bytes memory payload_, uint256 value_) external {
        target = target_;
        payload = payload_;
        callValue = value_;
    }

    function onERC721Received(address, address, uint256, bytes calldata) external returns (bytes4) {
        ++calls;
        (success, result) = target.call{ value: callValue }(payload);
        return IERC721Receiver.onERC721Received.selector;
    }
}

contract HookTreasury {
    address public target;
    bytes public payload;
    uint256 public callValue;
    bool public success;
    bytes public result;
    bool public reject;
    uint256 public calls;

    function configure(address target_, bytes memory payload_, uint256 value_, bool reject_) external {
        target = target_;
        payload = payload_;
        callValue = value_;
        reject = reject_;
    }

    receive() external payable {
        ++calls;
        if (reject) revert("treasury rejected");
        if (target != address(0)) (success, result) = target.call{ value: callValue }(payload);
    }
}

/// @dev Test-only receiver calls a force-send fixture. The force-send itself uses actual EVM semantics.
contract InjectingTreasury {
    address public forceSender;

    function configure(address sender) external {
        forceSender = sender;
    }

    receive() external payable {
        (bool ok,) = forceSender.call("");
        require(ok, "force-send fixture failed");
    }
}

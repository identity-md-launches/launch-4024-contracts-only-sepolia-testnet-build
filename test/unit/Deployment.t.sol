// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { EinPaperProofNFT } from "../../src/EinPaperProofNFT.sol";
import { EinTileBaseV2 } from "../../src/EinTileBaseV2.sol";
import { DeploymentInputs } from "../../script/DeploymentInputs.sol";

/// @dev Local constructor rehearsal. Nothing here broadcasts or reads a wallet/environment.
contract LocalFactoryProbe {
    function deployBoth(bytes memory paperCode, bytes memory tileCode)
        external
        returns (address p, address t)
    {
        assembly ("memory-safe") {
            p := create2(0, add(paperCode, 32), mload(paperCode), 1)
            t := create2(0, add(tileCode, 32), mload(tileCode), 2)
        }
        require(p != address(0) && t != address(0), "constructor failed");
    }

    function attemptPayableConstructor(bytes memory code) external payable returns (address created) {
        assembly ("memory-safe") { created := create(callvalue(), add(code, 32), mload(code)) }
    }
}

contract DeploymentTest is Test {
    function test_factoryDeploysBothOnEmptySepoliaWithExplicitSafeOwner() public {
        vm.chainId(DeploymentInputs.CHAIN_ID);
        LocalFactoryProbe factory = new LocalFactoryProbe();
        (bytes memory paperCode, bytes memory tileCode) = initCodes();
        assertLe(paperCode.length, 49_152);
        assertLe(tileCode.length, 49_152);
        (address p, address t) = factory.deployBoth(paperCode, tileCode);
        assertEq(p, predict(address(factory), bytes32(uint256(1)), paperCode));
        assertEq(t, predict(address(factory), bytes32(uint256(2)), tileCode));
        EinPaperProofNFT paper = EinPaperProofNFT(payable(p));
        EinTileBaseV2 tiles = EinTileBaseV2(payable(t));
        assertEq(paper.owner(), DeploymentInputs.HOUSE_SAFE);
        assertEq(paper.treasury(), DeploymentInputs.HOUSE_SAFE);
        assertEq(tiles.owner(), DeploymentInputs.HOUSE_SAFE);
        assertEq(tiles.treasury(), DeploymentInputs.HOUSE_SAFE);
        assertTrue(paper.owner() != address(factory));
        assertTrue(tiles.owner() != address(factory));
        assertEq(paper.mintPrice(), DeploymentInputs.PAPER_PRICE);
        assertEq(tiles.mintPrice(), DeploymentInputs.TILE_PRICE);
        assertEq(paper.totalSupply(), 0);
        assertEq(tiles.totalSupply(), 0);
        assertEq(p.balance, 0);
        assertEq(t.balance, 0);
        assertEq(tiles.ERC6551_REGISTRY().code.length, 0, "constructors must not require dependencies");
        assertEq(tiles.accountImplementation(), address(0));
        assertEq(tiles.neighbourResolver(), address(0));
        assertEq(DeploymentInputs.paperConstructorArgs().length, 96);
        assertEq(DeploymentInputs.tileConstructorArgs().length, 96);
    }

    function test_applicationRuntimeFitsAndContainsNoReachableEscapeOpcodes() public {
        LocalFactoryProbe factory = new LocalFactoryProbe();
        (bytes memory paperCode, bytes memory tileCode) = initCodes();
        (address p, address t) = factory.deployBoth(paperCode, tileCode);
        checkRuntime(p.code);
        checkRuntime(t.code);
    }

    function test_nonpayableConstructorsRejectDeploymentValue() public {
        LocalFactoryProbe factory = new LocalFactoryProbe();
        (bytes memory paperCode, bytes memory tileCode) = initCodes();
        vm.deal(address(this), 2);
        assertEq(factory.attemptPayableConstructor{ value: 1 }(paperCode), address(0));
        assertEq(factory.attemptPayableConstructor{ value: 1 }(tileCode), address(0));
    }

    function initCodes() private pure returns (bytes memory p, bytes memory t) {
        p = bytes.concat(type(EinPaperProofNFT).creationCode, DeploymentInputs.paperConstructorArgs());
        t = bytes.concat(type(EinTileBaseV2).creationCode, DeploymentInputs.tileConstructorArgs());
    }

    function predict(address deployer, bytes32 salt, bytes memory code) private pure returns (address) {
        return address(
            uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), deployer, salt, keccak256(code)))))
        );
    }

    /// @dev Same conservative reachability walk as the supplied protected floor, without its environment.
    function checkRuntime(bytes memory code) private pure {
        assertGt(code.length, 0);
        assertLe(code.length, 24_576);
        bool reachable = true;
        for (uint256 i; i < code.length; ++i) {
            uint8 op = uint8(code[i]);
            if (op == 0x5b) reachable = true;
            if (op >= 0x60 && op <= 0x7f) {
                i += op - 0x5f;
                continue;
            }
            if (reachable) {
                assertTrue(op != 0xf4 && op != 0xf2 && op != 0xff, "forbidden application opcode");
            }
            if (op == 0x00 || op == 0x56 || op == 0xf3 || op == 0xfd || op == 0xfe || op == 0xff) {
                reachable = false;
            }
        }
    }
}

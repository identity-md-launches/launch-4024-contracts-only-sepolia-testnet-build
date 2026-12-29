// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @notice Parameters for IMD's later Sepolia factory deployment; this library never broadcasts.
library DeploymentInputs {
    uint256 internal constant CHAIN_ID = 11_155_111;
    address internal constant HOUSE_SAFE = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;
    uint256 internal constant PAPER_PRICE = 0.005 ether;
    uint256 internal constant TILE_PRICE = 0.005 ether;

    function paperConstructorArgs() internal pure returns (bytes memory) {
        return abi.encode(HOUSE_SAFE, HOUSE_SAFE, PAPER_PRICE);
    }

    function tileConstructorArgs() internal pure returns (bytes memory) {
        return abi.encode(HOUSE_SAFE, HOUSE_SAFE, TILE_PRICE);
    }
}

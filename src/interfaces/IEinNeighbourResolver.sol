// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @notice Adapter for the canonical L=18 CASPr geography, configured once by the collection owner.
/// @dev No geography is inferred from integer proximity. The implementation must define the canonical
/// encoding, oriented slots, bundled neighbour, boundaries and seams. A missing edge returns false.
interface IEinNeighbourResolver {
    function neighbour(uint64 tileId18, uint8 slot) external view returns (bool exists, uint64 childTile18);
}


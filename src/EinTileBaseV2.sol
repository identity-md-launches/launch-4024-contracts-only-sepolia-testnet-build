// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { EinNonCustodial721 } from "./base/EinNonCustodial721.sol";
import { IEinTileBaseV2 } from "./interfaces/IEin.sol";
import { IEinNeighbourResolver } from "./interfaces/IEinNeighbourResolver.sol";
import { IERC6551Registry } from "./interfaces/IERC6551Registry.sol";

/// @notice Unique L=18 tiles, each with one bundled bit and up to five certified neighbour expansions.
contract EinTileBaseV2 is EinNonCustodial721, IEinTileBaseV2 {
    uint64 public constant MAX_TILE_SUPPLY = 732_433_546_689_075;
    address public constant ERC6551_REGISTRY = 0x000000006551c19487814612e58FE06813775758;
    bytes32 public constant ACCOUNT_SALT = bytes32(0);

    struct Tile {
        uint64 tileId18;
        uint8 mask6;
        uint256 parentId;
    }

    uint256 public totalSupply;
    mapping(uint64 tileId18 => bool) public occupied;
    mapping(uint256 tokenId => Tile) private _tiles;
    mapping(uint256 tokenId => mapping(uint8 slot => uint256 childTokenId)) public childAt;

    // Write-once settings implement the assignment's missing-external-value rule. They are immutable
    // after installation, not Solidity immutable variables. Until configured, the respective feature is off.
    address public accountImplementation;
    bytes32 public accountImplementationCodehash;
    address public neighbourResolver;
    bytes32 public neighbourResolverCodehash;

    error TileOutOfRange(uint64 tileId18);
    error TileOccupied(uint64 tileId18);
    error SupplyCapReached();
    error InvalidInitialMask(uint8 mask6);
    error ParentRequiresExpansion();
    error InvalidSlot(uint8 slot);
    error SlotTaken(uint256 tokenId, uint8 slot);
    error NeighboursNotConfigured();
    error AccountNotConfigured();
    error AlreadyConfigured();
    error InvalidDependency(address dependency);
    error DependencyCodeChanged(address dependency);
    error NotNeighbour(uint64 tileId18, uint8 slot, uint64 childTile18);
    error NeighbourQueryFailed();

    event TileMinted(uint256 indexed tokenId, uint64 indexed tileId18, uint256 indexed parentId, address to);
    event Expanded(uint256 indexed tokenId, uint8 indexed slot, uint256 indexed childTokenId);
    event AccountImplementationConfigured(address indexed implementation, bytes32 codehash);
    event NeighbourResolverConfigured(address indexed resolver, bytes32 codehash);

    constructor(address owner_, address treasury_, uint256 price_)
        EinNonCustodial721("EIN Tile Base v2", "EINTB", owner_, treasury_, price_)
    { }

    /// @notice Direct mint creates a root: parentId must be 0 and mask6 must be 1 (bundled bit only).
    /// Child creation goes exclusively through expand so callers cannot forge parent links/occupied slots.
    /// Token ID is tileId18 + 1, preserving token ID 0 as the unambiguous root-parent sentinel.
    function mint(address to, uint64 tileId18, uint256 parentId, uint8 mask6)
        external
        payable
        override
        nonReentrant
    {
        _checkPayment();
        if (parentId != 0) revert ParentRequiresExpansion();
        if (mask6 != 1) revert InvalidInitialMask(mask6);
        _mintTile(to, tileId18, 0, true);
        _forwardPayment();
    }

    function expand(uint256 tokenId, uint8 slot, uint64 childTile18) external payable override nonReentrant {
        _checkPayment();
        address holder = _requireHolder(tokenId);
        if (slot == 0 || slot > 5) revert InvalidSlot(slot);
        Tile storage parent = _tiles[tokenId];
        uint8 bit = uint8(1 << slot);
        if (parent.mask6 & bit != 0) revert SlotTaken(tokenId, slot);
        _checkAvailable(childTile18);
        _checkNeighbour(parent.tileId18, slot, childTile18);

        uint256 childTokenId = uint256(childTile18) + 1;
        parent.mask6 |= bit;
        childAt[tokenId][slot] = childTokenId;
        emit Expanded(tokenId, slot, childTokenId);
        emit MetadataUpdate(tokenId);
        // The child goes to the caller, which already holds the parent and chose to call: a receiver
        // check would only lock out holder contracts without onERC721Received, so none is made here.
        _mintTile(holder, childTile18, tokenId, false);
        _forwardPayment();
    }

    function tile(uint256 tokenId)
        external
        view
        override
        returns (uint64 tileId18, uint256 parentId, uint8 mask6)
    {
        _requireOwned(tokenId);
        Tile storage t = _tiles[tokenId];
        return (t.tileId18, t.parentId, t.mask6);
    }

    /// @notice Predicts only; creating/funding a TBA is a separate action through the canonical registry.
    function account(uint256 tokenId) external view override returns (address) {
        _requireOwned(tokenId);
        address implementation = accountImplementation;
        if (implementation == address(0)) revert AccountNotConfigured();
        _checkCode(implementation, accountImplementationCodehash);
        if (ERC6551_REGISTRY.code.length == 0) revert InvalidDependency(ERC6551_REGISTRY);
        return IERC6551Registry(ERC6551_REGISTRY)
            .account(implementation, ACCOUNT_SALT, block.chainid, address(this), tokenId);
    }

    function setAccountImplementation(address implementation) external onlyOwner {
        if (accountImplementation != address(0)) revert AlreadyConfigured();
        if (implementation == address(0) || implementation.code.length == 0) {
            revert InvalidDependency(implementation);
        }
        accountImplementation = implementation;
        accountImplementationCodehash = implementation.codehash;
        emit AccountImplementationConfigured(implementation, implementation.codehash);
    }

    function setNeighbourResolver(address resolver) external onlyOwner {
        if (neighbourResolver != address(0)) revert AlreadyConfigured();
        if (resolver == address(0) || resolver.code.length == 0) revert InvalidDependency(resolver);
        neighbourResolver = resolver;
        neighbourResolverCodehash = resolver.codehash;
        emit NeighbourResolverConfigured(resolver, resolver.codehash);
    }

    function treasury() public view override(EinNonCustodial721, IEinTileBaseV2) returns (address) {
        return super.treasury();
    }

    function licence() public pure override(EinNonCustodial721, IEinTileBaseV2) returns (string memory) {
        return super.licence();
    }

    function supportsInterface(bytes4 interfaceId) public view override returns (bool) {
        return interfaceId == type(IEinTileBaseV2).interfaceId || super.supportsInterface(interfaceId);
    }

    function _checkAvailable(uint64 tileId18) private view {
        if (tileId18 >= MAX_TILE_SUPPLY) revert TileOutOfRange(tileId18);
        if (occupied[tileId18]) revert TileOccupied(tileId18);
    }

    function _mintTile(address to, uint64 tileId18, uint256 parentId, bool checkReceiver) private {
        _checkAvailable(tileId18);
        if (totalSupply >= MAX_TILE_SUPPLY) revert SupplyCapReached();
        uint256 tokenId = uint256(tileId18) + 1;
        occupied[tileId18] = true;
        _tiles[tokenId] = Tile({ tileId18: tileId18, mask6: 1, parentId: parentId });
        ++totalSupply;
        emit TileMinted(tokenId, tileId18, parentId, to);
        if (checkReceiver) _safeMint(to, tokenId);
        else _mint(to, tokenId);
    }

    function _checkNeighbour(uint64 tileId18, uint8 slot, uint64 childTile18) private view {
        address resolver = neighbourResolver;
        if (resolver == address(0)) revert NeighboursNotConfigured();
        _checkCode(resolver, neighbourResolverCodehash);
        try IEinNeighbourResolver(resolver).neighbour(tileId18, slot) returns (bool found, uint64 child) {
            if (!found || child != childTile18) revert NotNeighbour(tileId18, slot, childTile18);
        } catch {
            revert NeighbourQueryFailed();
        }
    }

    function _checkCode(address dependency, bytes32 expectedHash) private view {
        if (dependency.code.length == 0 || dependency.codehash != expectedHash) {
            revert DependencyCodeChanged(dependency);
        }
    }
}


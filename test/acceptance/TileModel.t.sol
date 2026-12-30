// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { ModelBase } from "./ModelBase.sol";
import { AcceptanceBase, ModalTreasury, Universe, UniverseResolver } from "./AcceptanceBase.sol";
import { EinTileBaseV2 } from "../../src/EinTileBaseV2.sol";
import { EinNonCustodial721 } from "../../src/base/EinNonCustodial721.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { IERC721Errors } from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";

/// @dev 32 tiles in a cyclic fixture graph, so expansions keep meeting occupied places.
contract TileModel is ModelBase {
    EinTileBaseV2 public immutable tiles;
    address public immutable resolver;
    address public installed;

    mapping(uint64 tileId18 => bool) public taken;
    mapping(uint256 id => uint256) public parentOf;
    mapping(uint256 id => uint8) public maskOf;
    mapping(uint256 id => mapping(uint8 slot => uint256)) public childOf;
    uint256 public roots;
    uint256 public expansions;

    constructor(EinTileBaseV2 tiles_, address owner_, address resolver_) ModelBase(tiles_, owner_) {
        tiles = tiles_;
        resolver = resolver_;
    }

    function installResolver(uint256 callerSeed, uint256 kind) external {
        address caller = kind % 2 == 0 ? owner : _actor(callerSeed);
        address candidate = kind % 5 == 4 ? _actor(kind % 4) : resolver;
        _rule(caller != owner, Ownable.OwnableUnauthorizedAccount.selector);
        if (installed != address(0)) _rule(true, EinTileBaseV2.AlreadyConfigured.selector);
        else _rule(candidate != resolver, EinTileBaseV2.InvalidDependency.selector);
        if (_call(caller, 0, abi.encodeCall(tiles.setNeighbourResolver, (candidate)))) installed = candidate;
    }

    function mintRoot(uint256 callerSeed, uint256 toSeed, uint256 tileSeed, uint256 valueSeed, uint256 change)
        external
    {
        uint64 tileId18 = change % 10 == 0 ? uint64(tileSeed) : Universe.tileAt(tileSeed);
        if (change % 10 == 1) tileId18 = Universe.LIMIT + uint64(tileSeed % 3);
        // Tiles outside the 32 would escape the model's enumeration; keep only the invalid ones.
        (bool known,) = Universe.indexOf(tileId18);
        if (!known && tileId18 < Universe.LIMIT) tileId18 = Universe.tileAt(tileSeed);
        uint256 parent = change % 10 == 2 ? tileSeed : 0;
        uint8 mask = change % 10 == 3 ? uint8(tileSeed >> 64) : 1;
        address to = toSeed % 11 == 10 ? address(0) : _actor(toSeed);
        uint256 value = _value(valueSeed);

        _paymentRules(value);
        _rule(parent != 0, EinTileBaseV2.ParentRequiresExpansion.selector);
        _rule(mask != 1, EinTileBaseV2.InvalidInitialMask.selector);
        _rule(tileId18 >= Universe.LIMIT, EinTileBaseV2.TileOutOfRange.selector);
        _rule(taken[tileId18], EinTileBaseV2.TileOccupied.selector);
        _rule(to == address(0) || to == actors[4], IERC721Errors.ERC721InvalidReceiver.selector);
        if (_call(_actor(callerSeed), value, abi.encodeCall(tiles.mint, (to, tileId18, parent, mask)))) {
            _record(tileId18, 0, to);
            ++roots;
        }
    }

    function expand(uint256 callerSeed, uint256 idSeed, uint8 slotSeed, uint256 valueSeed, uint256 change)
        external
    {
        idSeed %= Universe.SIZE;
        uint256 id = _anyId(idSeed);
        // Look for a minted tile first, so that most attempts are about a tile that exists.
        for (uint256 i; i < Universe.SIZE && holderOf[id] == address(0) && change % 16 != 0; ++i) {
            id = _anyId(++idSeed);
        }
        address holder = holderOf[id];
        address caller = change % 16 == 1 || holder == address(0) ? _actor(callerSeed) : holder;
        uint8 slot = change % 16 == 2 ? slotSeed : slotSeed % 5 + 1;
        uint64 tileId18 = uint64(id - 1);
        (bool exists, uint64 neighbour) = Universe.edge(tileId18, slot);
        uint64 child = neighbour;
        if (change % 16 == 3) child = Universe.tileAt(change / 16);
        if (change % 16 == 4) child = Universe.LIMIT + uint64(change % 1000);
        uint256 value = _value(valueSeed);

        _paymentRules(value);
        if (holder == address(0)) _rule(true, IERC721Errors.ERC721NonexistentToken.selector);
        else _rule(caller != holder, EinNonCustodial721.NotTokenHolder.selector);
        bool legalSlot = slot >= 1 && slot <= 5;
        _rule(!legalSlot, EinTileBaseV2.InvalidSlot.selector);
        _rule(legalSlot && childOf[id][slot] != 0, EinTileBaseV2.SlotTaken.selector);
        _rule(child >= Universe.LIMIT, EinTileBaseV2.TileOutOfRange.selector);
        _rule(taken[child], EinTileBaseV2.TileOccupied.selector);
        if (installed == address(0)) _rule(true, EinTileBaseV2.NeighboursNotConfigured.selector);
        else if (legalSlot) _rule(!exists || child != neighbour, EinTileBaseV2.NotNeighbour.selector);
        if (_call(caller, value, abi.encodeCall(tiles.expand, (id, slot, child)))) {
            childOf[id][slot] = uint256(child) + 1;
            maskOf[id] += uint8(2 ** slot);
            _record(child, id, holder);
            ++expansions;
        }
    }

    struct View {
        address holder;
        uint8 flags;
        uint8 mask;
        uint256 parent;
        uint256[6] children;
        uint256[6] parentsOfChildren;
    }

    /// @dev One read per tile keeps the campaign fast.
    function viewOf(uint256 id) external view returns (View memory v) {
        (v.holder, v.flags, v.mask, v.parent) = (holderOf[id], flagsOf[id], maskOf[id], parentOf[id]);
        for (uint8 slot = 1; slot < 6; ++slot) {
            v.children[slot] = childOf[id][slot];
            if (v.children[slot] != 0) v.parentsOfChildren[slot] = parentOf[v.children[slot]];
        }
    }

    function takenPlaces() external view returns (bool[] memory places) {
        places = new bool[](Universe.SIZE);
        for (uint256 i; i < Universe.SIZE; ++i) {
            places[i] = taken[Universe.tileAt(i)];
        }
    }

    function _record(uint64 tileId18, uint256 parent, address holder) private {
        uint256 id = uint256(tileId18) + 1;
        taken[tileId18] = true;
        parentOf[id] = parent;
        maskOf[id] = 1;
        holderOf[id] = holder;
        ++supply;
        _paid();
    }

    function _anyId(uint256 seed) internal pure override returns (uint256) {
        return uint256(Universe.tileAt(seed)) + 1;
    }
}

contract TileModelInvariantTest is AcceptanceBase {
    TileModel private model;
    address private resolver;

    function setUp() public override {
        super.setUp();
        resolver = address(new UniverseResolver());
        tiles = new EinTileBaseV2(SAFE, address(new ModalTreasury()), PRICE);
        model = new TileModel(tiles, SAFE, resolver);
        model.mintRoot(0, 0, 0, 1, 9);
        bytes4[] memory actions = new bytes4[](13);
        actions[0] = actions[1] = actions[2] = actions[3] = model.expand.selector; // weighted
        actions[4] = model.mintRoot.selector;
        actions[5] = actions[6] = model.installResolver.selector;
        actions[7] = model.transfer.selector;
        actions[8] = model.setFlag.selector;
        actions[9] = model.handOver.selector;
        actions[10] = model.forceEther.selector;
        actions[11] = model.setTreasuryMode.selector;
        actions[12] = model.sendEther.selector;
        targetSelector(FuzzSelector({ addr: address(model), selectors: actions }));
        targetContract(address(model));
    }

    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 100
    function invariant_tilesMatchTheirModel() public view {
        assertEq(model.violation(), "");
        assertEq(address(tiles).balance, model.idle(), "holds ETH nobody forced in");
        assertEq(address(model.treasury()).balance, model.earned(), "treasury not paid exactly");
        assertEq(tiles.totalSupply(), model.supply());
        assertEq(model.supply(), model.roots() + model.expansions());
        assertEq(tiles.owner(), model.owner());
        assertEq(tiles.neighbourResolver(), model.installed());
        assertFalse(tiles.occupied(LIMIT));
        uint256 filled;
        bool[] memory taken = model.takenPlaces();
        for (uint256 i; i < Universe.SIZE; ++i) {
            uint64 tileId18 = Universe.tileAt(i);
            assertEq(tiles.occupied(tileId18), taken[i]);
            if (taken[i]) filled += _checkTile(tileId18);
        }
        // Every expansion filled exactly one slot somewhere, and no slot filled itself.
        assertEq(filled, model.expansions());
    }

    function _checkTile(uint64 tileId18) private view returns (uint256 children) {
        uint256 id = uint256(tileId18) + 1;
        TileModel.View memory v = model.viewOf(id);
        (uint64 actual, uint256 parent, uint8 mask) = tiles.tile(id);
        assertEq(actual, tileId18);
        assertEq(parent, v.parent);
        assertEq(mask, v.mask);
        assertTrue(mask & 1 == 1 && mask < 64, "mask outside its six bits");
        assertEq(tiles.ownerOf(id), v.holder);
        assertEq(tiles.consent(id), v.flags & 1 != 0);
        assertEq(tiles.governance(id), v.flags & 2 != 0);
        for (uint8 slot = 1; slot < 6; ++slot) {
            uint256 child = tiles.childAt(id, slot);
            assertEq(child, v.children[slot]);
            assertEq(child != 0, mask >> slot & 1 == 1);
            if (child == 0) continue;
            ++children;
            assertEq(v.parentsOfChildren[slot], id, "a child with another parent");
        }
        assertLe(children, 5);
    }

    /// @dev The campaign is only worth its depth if these actions reach both outcomes; a fixed walk shows it.
    function test_modelWalkReachesExpansionsAndRefusals() public {
        model.installResolver(0, 0);
        for (uint256 i; i < 300; ++i) {
            uint256 r = uint256(keccak256(abi.encode("tile walk", i)));
            if (i % 6 == 0) model.mintRoot(r, r >> 8, r >> 16, r >> 24, r >> 32);
            else if (i % 6 == 1) model.transfer(r, r >> 8, r >> 16, true, false);
            else model.expand(r, r >> 8, uint8(r >> 16), r >> 24, r >> 32);
        }
        invariant_tilesMatchTheirModel();
        assertGt(model.expansions(), 10);
        assertGt(model.roots(), 3);
        assertGt(model.refused(), 40);
    }
}

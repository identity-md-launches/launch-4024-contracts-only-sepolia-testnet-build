// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { EinPaperProofNFT } from "../../src/EinPaperProofNFT.sol";
import { EinTileBaseV2 } from "../../src/EinTileBaseV2.sol";
import { EinNonCustodial721 } from "../../src/base/EinNonCustodial721.sol";
import { IEinPaperProofNFT } from "../../src/interfaces/IEin.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { CanonicalRegistry } from "../helpers/CanonicalRegistry.sol";

/// @dev Stateful actions plus an independent ghost model. Expected rejections are checked explicitly;
/// unexpected reverts fail the campaign (fail_on_revert=true). No forks, environment, FFI or network.
contract EinHandler is Test {
    uint64 private constant LIMIT = 732_433_546_689_075;
    uint256 private constant PRICE = 0.005 ether;
    EinPaperProofNFT public immutable paper;
    EinTileBaseV2 public immutable tiles;
    address public immutable safe;
    address[4] public actors;

    struct PaperModel {
        bytes32 proofHash;
        bytes32 packHash;
        bytes32 correctionsHash;
        address owner;
        uint8 flags;
    }

    struct TileModel {
        uint64 tileId18;
        uint256 parent;
        uint8 mask;
        address owner;
        uint8 flags;
    }

    mapping(uint256 => PaperModel) public paperModel;
    mapping(uint256 => TileModel) public tileModel;
    mapping(uint256 => mapping(uint8 => uint256)) public childModel;
    mapping(uint256 => address) public accountModel;
    mapping(uint256 => bytes32) public registeredModel;
    uint256[] private _papers;
    uint256[] private _tiles;
    uint256 public paidOperations;
    uint256 public forcedWei;
    uint256 public expansions;
    uint256 public transfers;
    uint256 public rejectedCalls;
    uint256 public lastSalePrice;
    uint256 private _nonce;

    constructor(EinPaperProofNFT paper_, EinTileBaseV2 tiles_, address safe_) {
        paper = paper_;
        tiles = tiles_;
        safe = safe_;
        for (uint256 i; i < actors.length; ++i) {
            actors[i] = makeAddr(string.concat("stateful-actor-", vm.toString(i)));
            vm.deal(actors[i], 1e35);
        }
    }

    function paperCount() external view returns (uint256) {
        return _papers.length;
    }

    function tileCount() external view returns (uint256) {
        return _tiles.length;
    }

    function paperAt(uint256 index) external view returns (uint256) {
        return _papers[index];
    }

    function tileAt(uint256 index) external view returns (uint256) {
        return _tiles[index];
    }

    function mintPaper(uint256 entropy, uint8 recipientSeed) public {
        uint256 nonce = _nonce++;
        bytes32 merkle = keccak256(abi.encode("paper", nonce, entropy));
        IEinPaperProofNFT.Proof memory p = IEinPaperProofNFT.Proof(
            merkle,
            keccak256(abi.encode("lean", entropy)),
            keccak256(abi.encode("audit", nonce)),
            uint32(entropy),
            uint8(entropy >> 32)
        );
        uint256 id = uint256(keccak256(abi.encodePacked(merkle)));
        address recipient = actors[recipientSeed % 4];
        string memory pack = string.concat("fixture://paper/", vm.toString(nonce));
        vm.prank(safe);
        paper.registerPaper(recipient, p, pack, "");
        registeredModel[id] = keccak256(abi.encode(recipient, p, keccak256(bytes(pack)), keccak256("")));
        vm.prank(actors[(uint256(recipientSeed) + 1) % 4]);
        paper.mint{ value: PRICE }(recipient, id, p, pack, "");
        paperModel[id] =
            PaperModel(keccak256(abi.encode(p)), keccak256(bytes(pack)), keccak256(""), recipient, 0);
        _papers.push(id);
        ++paidOperations;
    }

    function mintTile(uint64 entropy, uint8 recipientSeed) public {
        // Mix small fixtures (expandable trees) and values spanning the entire valid Earth ID range.
        uint64 tileId18 = entropy % 2 == 0 ? entropy % 4096 : entropy % LIMIT;
        if (tiles.occupied(tileId18)) return;
        address recipient = actors[recipientSeed % 4];
        vm.prank(actors[(uint256(recipientSeed) + 1) % 4]);
        tiles.mint{ value: PRICE }(recipient, tileId18, 0, 1);
        _recordTile(tileId18, 0, recipient);
        ++paidOperations;
    }

    function expand(uint256 parentSeed, uint8 slotSeed) public {
        if (_tiles.length == 0) return;
        uint256 parent = _tiles[parentSeed % _tiles.length];
        TileModel storage p = tileModel[parent];
        uint8 slot = uint8(uint256(slotSeed) % 5 + 1);
        uint8 bit = uint8(1 << slot);
        if (p.mask & bit != 0) return;
        uint256 candidate = uint256(p.tileId18) * 6 + slot + 1;
        if (candidate >= LIMIT || tiles.occupied(uint64(candidate))) return;
        address holder = p.owner;
        vm.prank(holder);
        tiles.expand{ value: PRICE }(parent, slot, uint64(candidate));
        p.mask |= bit;
        childModel[parent][slot] = candidate + 1;
        _recordTile(uint64(candidate), parent, holder);
        ++expansions;
        ++paidOperations;
    }

    function transferPaper(uint256 tokenSeed, uint8 recipientSeed, bool safeTransfer) external {
        if (_papers.length == 0) return;
        uint256 id = _papers[tokenSeed % _papers.length];
        PaperModel storage p = paperModel[id];
        address to = actors[recipientSeed % 4];
        vm.prank(p.owner);
        if (safeTransfer) paper.safeTransferFrom(p.owner, to, id);
        else paper.transferFrom(p.owner, to, id);
        p.owner = to;
        p.flags = 0;
        ++transfers;
    }

    function transferTile(uint256 tokenSeed, uint8 recipientSeed, bool throughOperator) external {
        if (_tiles.length == 0) return;
        uint256 id = _tiles[tokenSeed % _tiles.length];
        TileModel storage t = tileModel[id];
        address to = actors[recipientSeed % 4];
        address holder = t.owner;
        if (throughOperator) {
            address approved = _other(holder);
            vm.prank(holder);
            tiles.approve(approved, id);
            vm.prank(approved);
            tiles.transferFrom(holder, to, id);
        } else {
            vm.prank(holder);
            tiles.safeTransferFrom(holder, to, id);
        }
        t.owner = to;
        t.flags = 0;
        ++transfers;
    }

    function flags(uint256 tokenSeed, uint8 bits, bool paperCollection) external {
        uint8 selected = bits & 3;
        if (paperCollection) {
            if (_papers.length == 0) return;
            uint256 id = _papers[tokenSeed % _papers.length];
            PaperModel storage p = paperModel[id];
            vm.startPrank(p.owner);
            paper.setConsent(id, selected & 1 != 0);
            paper.setGovernance(id, selected & 2 != 0);
            vm.stopPrank();
            p.flags = selected;
        } else {
            if (_tiles.length == 0) return;
            uint256 id = _tiles[tokenSeed % _tiles.length];
            TileModel storage t = tileModel[id];
            vm.startPrank(t.owner);
            tiles.setConsent(id, selected & 1 != 0);
            tiles.setGovernance(id, selected & 2 != 0);
            vm.stopPrank();
            t.flags = selected;
        }
    }

    function corrections(uint256 tokenSeed, uint256 entropy) external {
        if (_papers.length == 0) return;
        uint256 id = _papers[tokenSeed % _papers.length];
        string memory uri = entropy % 2 == 0 ? "" : string.concat("fixture://errata/", vm.toString(entropy));
        vm.prank(safe);
        paper.setCorrectionsURI(id, uri);
        paperModel[id].correctionsHash = keccak256(bytes(uri));
    }

    function forceThenMint(uint96 amount, uint256 entropy, uint8 recipientSeed) external {
        uint256 injection = uint256(amount) % 1 ether;
        vm.deal(address(paper), injection);
        forcedWei += injection;
        mintPaper(entropy, recipientSeed);
    }

    function rejectInvalidMutation(uint256 seed, uint8 kind) external {
        if (_papers.length == 0 || _tiles.length == 0) return;
        uint256 paperId = _papers[seed % _papers.length];
        uint256 tileId = _tiles[seed % _tiles.length];
        uint8 action = kind % 9;
        if (action == 0) {
            IEinPaperProofNFT.Proof memory p = paper.proofOf(paperId);
            _reject(
                address(paper),
                abi.encodeCall(paper.mint, (actors[0], paperId, p, "overwrite", "")),
                PRICE,
                actors[0],
                EinPaperProofNFT.DuplicateMerkle.selector
            );
        } else if (action == 1) {
            IEinPaperProofNFT.Proof memory p;
            p.merkle = bytes32(seed);
            uint256 wrong = uint256(keccak256(abi.encodePacked(p.merkle))) ^ 1;
            _reject(
                address(paper),
                abi.encodeCall(paper.mint, (actors[0], wrong, p, "", "")),
                PRICE,
                actors[0],
                EinPaperProofNFT.TokenIdMismatch.selector
            );
        } else if (action == 2) {
            _reject(
                address(tiles),
                abi.encodeCall(tiles.mint, (actors[0], tileModel[tileId].tileId18, 0, 1)),
                PRICE,
                actors[0],
                EinTileBaseV2.TileOccupied.selector
            );
        } else if (action == 3) {
            uint64 outside = uint64(uint256(LIMIT) + (seed % (uint256(type(uint64).max) - LIMIT + 1)));
            _reject(
                address(tiles),
                abi.encodeCall(tiles.mint, (actors[0], outside, 0, 1)),
                PRICE,
                actors[0],
                EinTileBaseV2.TileOutOfRange.selector
            );
        } else if (action == 4) {
            uint8 badSlot = seed % 2 == 0 ? 0 : 6;
            _reject(
                address(tiles),
                abi.encodeCall(tiles.expand, (tileId, badSlot, uint64(0))),
                PRICE,
                tileModel[tileId].owner,
                EinTileBaseV2.InvalidSlot.selector
            );
        } else if (action == 5) {
            _reject(
                address(tiles),
                abi.encodeCall(tiles.expand, (tileId, 1, uint64(0))),
                PRICE,
                _other(tileModel[tileId].owner),
                EinNonCustodial721.NotTokenHolder.selector
            );
        } else if (action == 6) {
            _reject(
                address(paper),
                abi.encodeCall(paper.setCorrectionsURI, (paperId, "bad")),
                0,
                actors[0],
                Ownable.OwnableUnauthorizedAccount.selector
            );
        } else if (action == 7) {
            _reject(
                address(tiles),
                abi.encodeCall(tiles.mint, (actors[0], uint64(0), 0, 1)),
                PRICE + 1,
                actors[0],
                EinNonCustodial721.IncorrectPayment.selector
            );
        } else {
            _reject(
                address(tiles),
                abi.encodeCall(tiles.setNeighbourResolver, (actors[0])),
                0,
                actors[0],
                Ownable.OwnableUnauthorizedAccount.selector
            );
        }
    }

    /// @dev Unverified, mis-verified and already-minted roots: nobody but the owner registers, and mint
    /// accepts nothing except the registered payload. Leaves no token and moves no fee.
    function rejectUnverifiedPaper(uint256 seed, uint8 kind) external {
        uint256 nonce = _nonce++;
        bytes32 merkle = keccak256(abi.encode("unverified", nonce, seed));
        IEinPaperProofNFT.Proof memory p =
            IEinPaperProofNFT.Proof(merkle, bytes32(seed), bytes32(nonce), uint32(seed), uint8(kind));
        uint256 id = uint256(keccak256(abi.encodePacked(merkle)));
        address author = actors[seed % 4];
        address squatter = _other(author);
        uint8 action = kind % 5;
        if (action == 0) {
            _reject(
                address(paper),
                abi.encodeCall(paper.mint, (squatter, id, p, "squat", "squat")),
                PRICE,
                squatter,
                EinPaperProofNFT.PaperNotRegistered.selector
            );
            return;
        }
        if (action == 1) {
            _reject(
                address(paper),
                abi.encodeCall(paper.registerPaper, (squatter, p, "squat", "")),
                0,
                squatter,
                Ownable.OwnableUnauthorizedAccount.selector
            );
            assertEq(paper.registeredMint(merkle), bytes32(0));
            return;
        }
        if (action == 2) {
            if (_papers.length == 0) return;
            uint256 minted = _papers[seed % _papers.length];
            IEinPaperProofNFT.Proof memory existing = paper.proofOf(minted);
            _reject(
                address(paper),
                abi.encodeCall(paper.registerPaper, (squatter, existing, "replacement", "")),
                0,
                safe,
                EinPaperProofNFT.DuplicateMerkle.selector
            );
            _reject(
                address(paper),
                abi.encodeCall(paper.unregisterPaper, (existing.merkle)),
                0,
                safe,
                EinPaperProofNFT.DuplicateMerkle.selector
            );
            return;
        }
        vm.prank(safe);
        paper.registerPaper(author, p, "fixture://verified", "");
        bytes memory attempt;
        if (action == 3) {
            attempt = abi.encodeCall(paper.mint, (squatter, id, p, "fixture://verified", ""));
        } else {
            IEinPaperProofNFT.Proof memory forged = p;
            uint256 field = seed % 6;
            if (field == 0) forged.lean = bytes32(uint256(p.lean) ^ 1);
            else if (field == 1) forged.imdTx = bytes32(uint256(p.imdTx) ^ 1);
            else if (field == 2) forged.theorems = p.theorems ^ 1;
            else if (field == 3) forged.axiomClass = p.axiomClass ^ 1;
            attempt = abi.encodeCall(
                paper.mint,
                (
                    author,
                    id,
                    forged,
                    field == 4 ? "fixture://forged" : "fixture://verified",
                    field == 5 ? "x" : ""
                )
            );
        }
        _reject(address(paper), attempt, PRICE, squatter, EinPaperProofNFT.RegistrationMismatch.selector);
        // The owner withdraws the registration; the root is unverified again and still unminted.
        vm.prank(safe);
        paper.unregisterPaper(merkle);
        _reject(
            address(paper),
            abi.encodeCall(paper.mint, (author, id, p, "fixture://verified", "")),
            PRICE,
            author,
            EinPaperProofNFT.PaperNotRegistered.selector
        );
        assertFalse(paper.merkleMinted(merkle));
    }

    function rejectETH(bool paperCollection, bool unknownSelector, uint96 amount) external {
        address target = paperCollection ? address(paper) : address(tiles);
        bytes memory data = unknownSelector ? abi.encodePacked(bytes4(0xdeadbeef)) : new bytes(0);
        _reject(
            target,
            data,
            uint256(amount) % 1 ether,
            actors[0],
            EinNonCustodial721.DirectPaymentRejected.selector
        );
    }

    function rejectNonNeighbour(uint256 parentSeed, uint8 slotSeed) external {
        if (_tiles.length == 0) return;
        uint256 id = _tiles[parentSeed % _tiles.length];
        TileModel memory p = tileModel[id];
        uint8 slot = uint8(uint256(slotSeed) % 5 + 1);
        if (p.mask & uint8(1 << slot) != 0) return;
        uint64 wrong = uint64((uint256(p.tileId18) * 6 + slot + 2) % LIMIT);
        if (tiles.occupied(wrong)) return;
        _reject(
            address(tiles),
            abi.encodeCall(tiles.expand, (id, slot, wrong)),
            PRICE,
            p.owner,
            EinTileBaseV2.NotNeighbour.selector
        );
    }

    function rejectTakenSlot(uint256 parentSeed, uint8 slotSeed) external {
        if (_tiles.length == 0) return;
        uint256 id = _tiles[parentSeed % _tiles.length];
        uint8 slot = uint8(uint256(slotSeed) % 5 + 1);
        TileModel memory p = tileModel[id];
        if (p.mask & uint8(1 << slot) == 0) return;
        _reject(
            address(tiles),
            abi.encodeCall(tiles.expand, (id, slot, uint64(0))),
            PRICE,
            p.owner,
            EinTileBaseV2.SlotTaken.selector
        );
    }

    function probeRoyalty(uint256 salePrice) external {
        lastSalePrice = salePrice;
        (address receiver, uint256 amount) = paper.royaltyInfo(0, salePrice);
        assertEq(receiver, safe);
        assertEq(amount, salePrice / 50);
        (receiver, amount) = tiles.royaltyInfo(0, salePrice);
        assertEq(receiver, safe);
        assertEq(amount, salePrice / 50);
    }

    function _recordTile(uint64 tileId18, uint256 parent, address holder) private {
        uint256 id = uint256(tileId18) + 1;
        tileModel[id] = TileModel(tileId18, parent, 1, holder, 0);
        accountModel[id] = CanonicalRegistry.predict(
            tiles.ERC6551_REGISTRY(), tiles.accountImplementation(), block.chainid, address(tiles), id
        );
        _tiles.push(id);
    }

    function _other(address holder) private view returns (address) {
        return holder == actors[0] ? actors[1] : actors[0];
    }

    function _reject(address target, bytes memory data, uint256 value, address caller, bytes4 expected)
        private
    {
        uint256 beforeSafe = safe.balance;
        uint256 paperSupply = paper.totalSupply();
        uint256 tileSupply = tiles.totalSupply();
        vm.prank(caller);
        (bool ok, bytes memory reason) = target.call{ value: value }(data);
        assertFalse(ok, "invalid action succeeded");
        assertEq(bytes4(reason), expected, "unexpected failure selector");
        assertEq(safe.balance, beforeSafe, "failed action moved fees");
        assertEq(paper.totalSupply(), paperSupply);
        assertEq(tiles.totalSupply(), tileSupply);
        ++rejectedCalls;
    }
}

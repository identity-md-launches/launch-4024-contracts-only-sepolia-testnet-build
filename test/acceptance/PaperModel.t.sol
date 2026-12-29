// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { ModelBase } from "./ModelBase.sol";
import { AcceptanceBase, ModalTreasury } from "./AcceptanceBase.sol";
import { EinPaperProofNFT } from "../../src/EinPaperProofNFT.sol";
import { IEinPaperProofNFT } from "../../src/interfaces/IEin.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { IERC721Errors } from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";

/// @dev Six roots only, so duplicates, replacements and re-registrations are common.
contract PaperModel is ModelBase {
    uint256 public constant ROOTS = 6;
    EinPaperProofNFT public immutable paper;

    struct Record {
        bool registered;
        bool minted;
        address to;
        uint256 variant;
        string corrections;
    }

    mapping(uint256 root => Record) public records;

    constructor(EinPaperProofNFT paper_, address owner_) ModelBase(paper_, owner_) {
        paper = paper_;
    }

    function rootAt(uint256 i) public pure returns (bytes32) {
        return i % ROOTS == 0 ? bytes32(0) : keccak256(abi.encode("model root", i % ROOTS));
    }

    function idAt(uint256 i) public pure returns (uint256) {
        return uint256(keccak256(abi.encodePacked(rootAt(i))));
    }

    /// @dev Variants differ from variant 0 in exactly one field each, so each field's binding is tested.
    function payload(uint256 root, uint256 variant)
        public
        pure
        returns (IEinPaperProofNFT.Proof memory p, string memory pack, string memory errata)
    {
        p = IEinPaperProofNFT.Proof(rootAt(root), bytes32(uint256(10)), bytes32(uint256(20)), 30, 40);
        pack = "ein://a";
        errata = "b";
        if (variant == 1) p.lean = bytes32(0);
        else if (variant == 2) p.imdTx = bytes32(0);
        else if (variant == 3) p.theorems = type(uint32).max;
        else if (variant == 4) p.axiomClass = type(uint8).max;
        else if (variant == 5) (pack, errata) = ("ein://ab", ""); // the same bytes, split elsewhere
        else if (variant == 6) errata = "c";
    }

    function register(uint256 callerSeed, uint256 root, uint256 toSeed, uint256 variant, bool asOwner)
        external
    {
        root %= ROOTS;
        variant %= 7;
        address caller = asOwner ? owner : _actor(callerSeed);
        address to = toSeed % 11 == 10 ? address(0) : _actor(toSeed);
        Record storage r = records[root];
        _rule(caller != owner, Ownable.OwnableUnauthorizedAccount.selector);
        _rule(r.minted, EinPaperProofNFT.DuplicateMerkle.selector);
        _rule(to == address(0), IERC721Errors.ERC721InvalidReceiver.selector);
        (IEinPaperProofNFT.Proof memory p, string memory pack, string memory errata) = payload(root, variant);
        if (_call(caller, 0, abi.encodeCall(paper.registerPaper, (to, p, pack, errata)))) {
            (r.registered, r.to, r.variant) = (true, to, variant);
        }
    }

    function unregister(uint256 callerSeed, uint256 root, bool asOwner) external {
        root %= ROOTS;
        address caller = asOwner ? owner : _actor(callerSeed);
        Record storage r = records[root];
        _rule(caller != owner, Ownable.OwnableUnauthorizedAccount.selector);
        if (r.minted) _rule(true, EinPaperProofNFT.DuplicateMerkle.selector);
        else _rule(!r.registered, EinPaperProofNFT.PaperNotRegistered.selector);
        if (_call(caller, 0, abi.encodeCall(paper.unregisterPaper, (rootAt(root))))) r.registered = false;
    }

    /// @dev Starts from what is registered and changes at most a few things about it.
    function mint(uint256 callerSeed, uint256 root, uint256 valueSeed, uint256 change, uint256 other)
        external
    {
        root %= ROOTS;
        Record storage r = records[root];
        address to = change % 8 == 0 ? _actor(other) : r.to;
        uint256 variant = change % 8 == 1 ? other % 7 : r.variant;
        uint256 id = change % 8 == 2 ? idAt(root + 1) : change % 8 == 3 ? other : idAt(root);
        uint256 value = _value(valueSeed);

        _paymentRules(value);
        _rule(id != idAt(root), EinPaperProofNFT.TokenIdMismatch.selector);
        if (r.minted) {
            _rule(true, EinPaperProofNFT.DuplicateMerkle.selector);
        } else if (!r.registered) {
            _rule(true, EinPaperProofNFT.PaperNotRegistered.selector);
        } else {
            _rule(to != r.to || variant != r.variant, EinPaperProofNFT.RegistrationMismatch.selector);
            _rule(to == actors[4], IERC721Errors.ERC721InvalidReceiver.selector);
        }
        (IEinPaperProofNFT.Proof memory p, string memory pack, string memory errata) = payload(root, variant);
        if (_call(_actor(callerSeed), value, abi.encodeCall(paper.mint, (to, id, p, pack, errata)))) {
            r.minted = true;
            r.corrections = errata;
            holderOf[id] = to;
            ++supply;
            _paid();
        }
    }

    function correct(uint256 callerSeed, uint256 root, bool asOwner, uint8 length) external {
        root %= ROOTS;
        address caller = asOwner ? owner : _actor(callerSeed);
        Record storage r = records[root];
        _rule(caller != owner, Ownable.OwnableUnauthorizedAccount.selector);
        _rule(!r.minted, IERC721Errors.ERC721NonexistentToken.selector);
        string memory uri = string(new bytes(length));
        if (_call(caller, 0, abi.encodeCall(paper.setCorrectionsURI, (idAt(root), uri)))) {
            r.corrections = uri;
        }
    }

    function _anyId(uint256 seed) internal pure override returns (uint256) {
        return idAt(seed);
    }
}

contract PaperModelInvariantTest is AcceptanceBase {
    PaperModel private model;

    function setUp() public override {
        super.setUp();
        paper = new EinPaperProofNFT(SAFE, address(new ModalTreasury()), PRICE);
        model = new PaperModel(paper, SAFE);
        // One paper is minted before the campaign, so no campaign is about an empty collection.
        model.register(0, 0, 0, 0, true);
        model.mint(1, 0, 1, 7, 0);
        bytes4[] memory actions = new bytes4[](13);
        actions[0] = actions[1] = actions[2] = model.mint.selector; // weighted
        actions[3] = actions[4] = model.register.selector;
        actions[5] = model.unregister.selector;
        actions[6] = model.correct.selector;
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
    function invariant_paperMatchesItsModel() public view {
        assertEq(model.violation(), "");
        assertEq(address(paper).balance, model.idle(), "holds ETH nobody forced in");
        assertEq(address(model.treasury()).balance, model.earned(), "treasury not paid exactly");
        assertEq(paper.totalSupply(), model.supply());
        assertEq(paper.owner(), model.owner());
        assertEq(paper.pendingOwner(), model.pendingOwner());
        assertEq(paper.treasury(), address(model.treasury()));
        for (uint256 i; i < model.ROOTS(); ++i) {
            _checkRoot(i);
        }
    }

    function _checkRoot(uint256 i) private view {
        (bool registered, bool minted, address to, uint256 variant, string memory corrections) =
            model.records(i);
        bytes32 root = model.rootAt(i);
        uint256 id = model.idAt(i);
        (IEinPaperProofNFT.Proof memory p, string memory pack, string memory errata) =
            model.payload(i, variant);
        assertEq(paper.merkleMinted(root), minted);
        assertEq(
            paper.registeredMint(root),
            registered
                ? keccak256(abi.encode(to, p, keccak256(bytes(pack)), keccak256(bytes(errata))))
                : bytes32(0)
        );
        if (!minted) {
            (bool exists,) = address(paper).staticcall(abi.encodeCall(paper.proofOf, (id)));
            assertFalse(exists, "a proof before its mint");
            return;
        }
        assertEq(paper.ownerOf(id), model.holderOf(id));
        assertEq(keccak256(abi.encode(paper.proofOf(id))), keccak256(abi.encode(p)), "proof changed");
        assertEq(paper.packURI(id), pack, "pack changed");
        assertEq(paper.correctionsURI(id), corrections);
        uint8 flags = model.flagsOf(id);
        assertEq(paper.consent(id), flags & 1 != 0);
        assertEq(paper.governance(id), flags & 2 != 0);
    }

    /// @dev The campaign is only worth its depth if these actions reach both outcomes; a fixed walk shows it.
    function test_modelWalkReachesMintsAndRefusals() public {
        for (uint256 i; i < 300; ++i) {
            uint256 r = uint256(keccak256(abi.encode("paper walk", i)));
            if (i % 3 == 0) model.register(r, r >> 8, r >> 16, r >> 24, r >> 32 & 3 != 0);
            else if (i % 3 == 1) model.mint(r, r >> 8, r >> 16, r >> 24, r >> 32);
            else model.correct(r, r >> 8, r >> 16 & 1 == 0, uint8(r >> 24));
        }
        invariant_paperMatchesItsModel();
        assertGe(model.supply(), 4);
        assertGt(model.accepted(), 40);
        assertGt(model.refused(), 40);
    }
}

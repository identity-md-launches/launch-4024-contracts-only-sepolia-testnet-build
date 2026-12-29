// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Vm } from "forge-std/Vm.sol";
import { AcceptanceBase, ForceSend } from "./AcceptanceBase.sol";
import { EinPaperProofNFT } from "../../src/EinPaperProofNFT.sol";
import { EinTileBaseV2 } from "../../src/EinTileBaseV2.sol";
import { EinNonCustodial721 } from "../../src/base/EinNonCustodial721.sol";
import { IEinPaperProofNFT } from "../../src/interfaces/IEin.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { IERC721Errors } from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import { IERC721Receiver } from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";

/// @dev Runs a scripted list of calls while its NFT arrives, when the collection still holds the fee.
contract ScriptedReceiver is IERC721Receiver {
    struct Step {
        address target;
        uint256 value;
        bytes data;
        bool ok;
        bytes result;
    }

    Step[] public steps;
    uint256 public collectionBalanceDuringCallback;

    receive() external payable { }

    function add(address target, uint256 value, bytes calldata data) external {
        steps.push(Step(target, value, data, false, ""));
    }

    function run(address target, bytes calldata data) external {
        (bool ok,) = target.call(data);
        require(ok, "setup call failed");
    }

    function outcome(uint256 i) external view returns (bool, bytes4) {
        return (steps[i].ok, bytes4(steps[i].result));
    }

    function onERC721Received(address, address, uint256, bytes calldata) external returns (bytes4) {
        if (collectionBalanceDuringCallback == 0) collectionBalanceDuringCallback = msg.sender.balance;
        uint256 n = steps.length;
        for (uint256 i; i < n; ++i) {
            Step storage s = steps[i];
            if (s.result.length != 0 || s.ok) continue;
            (s.ok, s.result) = s.target.call{ value: s.value }(s.data);
        }
        return IERC721Receiver.onERC721Received.selector;
    }
}

contract PaperAcceptanceTest is AcceptanceBase {
    bytes32 private constant ROOT = 0x95c14c29f6497714372e28ad8b472e677919e0fb32d3257cd278a3be4c938c4e;

    // ---- identity ----

    /// @dev Vectors computed outside Solidity: keccak256 of 32 zero bytes, and of 32 0xff bytes.
    function test_tokenIdMatchesKnownKeccakVectors() public {
        assertEq(
            mintPaper(bob, bytes32(0)), 0x290decd9548b62a8d60345a988386fc84ba6bc95484008f6362f93160ef3e563
        );
        assertEq(
            mintPaper(bob, bytes32(type(uint256).max)),
            0xa9c584056064687e149968cbab758a3376d22aedc6a55823d1b3ecbee81b8fb9
        );
        assertEq(paper.totalSupply(), 2);
    }

    /// @dev The IDs a careless client would send: the raw root, zero, max, and a hash of the hex text.
    function test_plausibleWrongIdsAreRefused() public {
        register(bob, ROOT);
        uint256[4] memory wrong = [
            uint256(ROOT),
            0,
            type(uint256).max,
            uint256(keccak256("95c14c29f6497714372e28ad8b472e677919e0fb32d3257cd278a3be4c938c4e"))
        ];
        for (uint256 i; i < wrong.length; ++i) {
            vm.expectRevert(
                abi.encodeWithSelector(EinPaperProofNFT.TokenIdMismatch.selector, idOf(ROOT), wrong[i])
            );
            vm.prank(alice);
            paper.mint{ value: PRICE }(bob, wrong[i], proofFor(ROOT), "ein://pack", "ein://errata");
        }
        assertFalse(paper.merkleMinted(ROOT));
        assertEq(SAFE.balance, 0);
    }

    function test_sameMintTwiceIsRefusedEvenAfterTransferAndOwnerChange() public {
        uint256 id = mintPaper(bob, ROOT);
        vm.prank(bob);
        paper.transferFrom(bob, alice, id);
        vm.prank(SAFE);
        paper.transferOwnership(alice);
        vm.startPrank(alice);
        paper.acceptOwnership();
        vm.expectRevert(abi.encodeWithSelector(EinPaperProofNFT.DuplicateMerkle.selector, ROOT));
        paper.registerPaper(alice, proofFor(ROOT), "ein://other", "");
        vm.expectRevert(abi.encodeWithSelector(EinPaperProofNFT.DuplicateMerkle.selector, ROOT));
        paper.mint{ value: PRICE }(bob, id, proofFor(ROOT), "ein://pack", "ein://errata");
        vm.stopPrank();
        assertEq(paper.totalSupply(), 1);
        assertEq(paper.ownerOf(id), alice);
        assertEq(SAFE.balance, PRICE);
    }

    /// @dev Values above the declared width must revert, never be truncated into a different record.
    function test_overwideProofFieldsAreRefusedNotTruncated() public {
        register(bob, ROOT);
        bytes memory data = paperCall(bob, ROOT);
        // selector | to | id | merkle | lean | imdTx | theorems | axiomClass | ...
        uint256[2] memory words = [uint256(5), 6];
        uint256[2] memory overflow = [uint256(1) << 32, 1 << 8];
        for (uint256 i; i < 2; ++i) {
            bytes memory wide = bytes.concat(data);
            uint256 at = 4 + 32 * words[i] + 32;
            assembly ("memory-safe") {
                let p := add(wide, at)
                mstore(p, or(mload(p), mload(add(overflow, mul(32, i)))))
            }
            vm.prank(alice);
            (bool accepted,) = address(paper).call{ value: PRICE }(wide);
            assertFalse(accepted, "overwide field accepted");
        }
        vm.prank(alice);
        (bool ok,) = address(paper).call{ value: PRICE }(data);
        assertTrue(ok, "the unmodified call must be the valid one");
    }

    // ---- corrections ----

    /// @dev Exactly one log: ERC-4906 MetadataUpdate(uint256) with the ID in data, not a topic.
    function test_correctionEmitsExactlyTheErc4906Event() public {
        uint256 id = mintPaper(bob, ROOT);
        vm.recordLogs();
        vm.prank(SAFE);
        paper.setCorrectionsURI(id, "ein://fixed");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1);
        assertEq(logs[0].emitter, address(paper));
        assertEq(logs[0].topics.length, 1);
        assertEq(logs[0].topics[0], keccak256("MetadataUpdate(uint256)"));
        assertEq(logs[0].data, abi.encode(id));
    }

    /// @dev Short, 31, 32 and long strings use different storage layouts; none may leave residue.
    function test_correctionsAcrossStorageLayoutsLeaveProofAndPackAlone() public {
        uint256 id = mintPaper(bob, ROOT);
        uint256 other = mintPaper(bob, keccak256("neighbouring paper"));
        bytes32 proofHash = keccak256(abi.encode(paper.proofOf(id)));
        uint256[8] memory lengths = [uint256(500), 31, 32, 0, 33, 1, 4096, 0];
        for (uint256 i; i < lengths.length; ++i) {
            bytes memory uri = new bytes(lengths[i]);
            for (uint256 j; j < uri.length; ++j) {
                uri[j] = bytes1(uint8(33 + (i + j) % 90));
            }
            vm.prank(SAFE);
            paper.setCorrectionsURI(id, string(uri));
            assertEq(bytes(paper.correctionsURI(id)), uri);
            assertEq(paper.packURI(id), "ein://pack");
            assertEq(paper.tokenURI(id), "ein://pack");
            assertEq(keccak256(abi.encode(paper.proofOf(id))), proofHash);
            assertEq(paper.correctionsURI(other), "ein://errata");
        }
    }

    function testFuzz_nobodyButTheOwnerCorrectsAPaper(address caller) public {
        vm.assume(caller != SAFE);
        uint256 id = mintPaper(bob, ROOT);
        vm.prank(bob);
        paper.approve(caller == bob ? alice : caller, id);
        bytes memory denied = abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, caller);
        vm.expectRevert(denied);
        vm.prank(caller);
        paper.setCorrectionsURI(id, "x");
        vm.expectRevert(denied);
        vm.prank(caller);
        paper.registerPaper(caller, proofFor("new"), "", "");
        assertEq(paper.correctionsURI(id), "ein://errata");
    }

    function test_ownerCannotCorrectAPaperThatIsOnlyRegistered() public {
        register(bob, ROOT);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, idOf(ROOT)));
        vm.prank(SAFE);
        paper.setCorrectionsURI(idOf(ROOT), "early");
    }

    // ---- callbacks while the fee is still held ----

    function test_receiverMayPassTheTokenOnDuringMint() public {
        ScriptedReceiver receiver = new ScriptedReceiver();
        uint256 id = idOf(ROOT);
        receiver.add(address(paper), 0, abi.encodeCall(paper.setConsent, (id, true)));
        receiver.add(address(paper), 0, abi.encodeCall(paper.transferFrom, (address(receiver), bob, id)));
        mintPaper(address(receiver), ROOT);
        assertEq(receiver.collectionBalanceDuringCallback(), PRICE);
        (bool consented,) = receiver.outcome(0);
        (bool moved,) = receiver.outcome(1);
        assertTrue(consented && moved);
        assertEq(paper.ownerOf(id), bob);
        assertFalse(paper.consent(id), "consent must not follow the token to its new holder");
        assertEq(address(paper).balance, 0);
        assertEq(SAFE.balance, PRICE);
    }

    /// @dev The worst receiver is one that is also the owner: the root is closed before it is called.
    function test_owningReceiverCannotReopenTheRootDuringMint() public {
        ScriptedReceiver owner = new ScriptedReceiver();
        vm.prank(SAFE);
        paper.transferOwnership(address(owner));
        owner.run(address(paper), abi.encodeCall(paper.acceptOwnership, ()));
        owner.add(address(paper), 0, abi.encodeCall(paper.unregisterPaper, (ROOT)));
        owner.add(
            address(paper), 0, abi.encodeCall(paper.registerPaper, (bob, proofFor(ROOT), "ein://swapped", ""))
        );
        uint256 id = mintPaper(address(owner), ROOT);
        for (uint256 i; i < 2; ++i) {
            (bool ok, bytes4 reason) = owner.outcome(i);
            assertFalse(ok);
            assertEq(reason, EinPaperProofNFT.DuplicateMerkle.selector);
        }
        assertEq(paper.packURI(id), "ein://pack");
        assertEq(paper.totalSupply(), 1);
    }

    /// @dev Each guard is per collection, so a nested mint in the other one is allowed and must balance.
    function test_mintingATileInsideAPaperMintLeavesBothEmpty() public {
        ScriptedReceiver receiver = new ScriptedReceiver();
        vm.deal(address(receiver), 1 ether);
        receiver.add(address(tiles), PRICE, abi.encodeCall(tiles.mint, (address(receiver), 5, 0, 1)));
        uint256 id = mintPaper(address(receiver), ROOT);
        (bool ok,) = receiver.outcome(0);
        assertTrue(ok);
        assertEq(paper.ownerOf(id), address(receiver));
        assertEq(tiles.ownerOf(6), address(receiver));
        assertEq(address(paper).balance, 0);
        assertEq(address(tiles).balance, 0);
        assertEq(SAFE.balance, 2 * PRICE);
    }

    /// @dev A receiver that forces ETH in during its callback cannot leave it there or block the mint.
    function test_ethForcedDuringTheCallbackIsForwardedToo() public {
        ForcingReceiver receiver = new ForcingReceiver{ value: 7 wei }();
        mintPaper(address(receiver), ROOT);
        assertEq(address(paper).balance, 0);
        assertEq(SAFE.balance, PRICE + 7);
    }

    function test_collectionsCannotReceiveEachOthersTokensBySafeMint() public {
        register(address(tiles), ROOT);
        bytes memory data = paperCall(address(tiles), ROOT);
        vm.prank(alice);
        (bool ok, bytes memory reason) = address(paper).call{ value: PRICE }(data);
        assertFalse(ok);
        assertEq(bytes4(reason), EinNonCustodial721.DirectPaymentRejected.selector);
        assertFalse(paper.merkleMinted(ROOT));
    }

    // ---- deployment and economics ----

    function test_oneCallDeploymentGivesTheFactoryNothing() public view {
        EinNonCustodial721[2] memory both =
            [EinNonCustodial721(payable(address(paper))), EinNonCustodial721(payable(address(tiles)))];
        for (uint256 i; i < 2; ++i) {
            assertEq(both[i].owner(), SAFE);
            assertEq(both[i].pendingOwner(), address(0));
            assertEq(both[i].treasury(), SAFE);
            assertEq(both[i].mintPrice(), PRICE);
            assertEq(both[i].licence(), "CC BY-NC 4.0; commercial licensing on application");
            assertEq(address(both[i]).balance, 0);
            assertLe(address(both[i]).code.length, 24_576);
        }
        assertEq(paper.name(), "EIN Paper Proof");
        assertEq(paper.symbol(), "EINP");
        assertEq(tiles.name(), "EIN Tile Base v2");
        assertEq(tiles.symbol(), "EINTB");
        assertEq(paper.totalSupply() + tiles.totalSupply(), 0);
    }

    /// @dev Bounds the 2% by its defining inequality in a form that cannot overflow, for every price.
    function testFuzz_royaltyIsTwoPercentRoundedDown(uint256 price, uint256 tokenId, uint256 extra)
        public
        view
    {
        (address to, uint256 amount) = paper.royaltyInfo(tokenId, price);
        (address tileTo, uint256 tileAmount) = tiles.royaltyInfo(tokenId, price);
        assertEq(to, SAFE);
        assertEq(tileTo, SAFE);
        assertEq(tileAmount, amount);
        assertLe(amount, type(uint256).max / 50);
        assertLe(amount * 50, price);
        assertLt(price - amount * 50, 50);
        extra = bound(extra, 0, type(uint256).max - price);
        (, uint256 more) = paper.royaltyInfo(tokenId, price + extra);
        assertGe(more, amount, "a higher price must not pay a lower royalty");
    }

    function test_royaltyEdges() public view {
        uint256[6] memory price = [uint256(0), 1, 49, 50, 99, type(uint256).max];
        uint256[6] memory due = [
            uint256(0),
            0,
            0,
            1,
            1,
            2315841784746323908471419700173758157065399693312811280789151680158262592798
        ];
        for (uint256 i; i < price.length; ++i) {
            (, uint256 amount) = paper.royaltyInfo(0, price[i]);
            assertEq(amount, due[i]);
            (, amount) = tiles.royaltyInfo(type(uint256).max, price[i]);
            assertEq(amount, due[i]);
        }
    }

    /// @dev Every function that takes no payment must refuse ETH, or the collection would keep it.
    function test_nonpayableFunctionsRefuseEther() public {
        uint256 id = mintPaper(bob, ROOT);
        mintTile(bob, 0);
        bytes[8] memory calls = [
            abi.encodeCall(paper.registerPaper, (bob, proofFor("x"), "", "")),
            abi.encodeCall(paper.setCorrectionsURI, (id, "")),
            abi.encodeCall(paper.transferOwnership, (bob)),
            abi.encodeCall(paper.mintPrice, ()),
            abi.encodeCall(tiles.setNeighbourResolver, (address(this))),
            abi.encodeCall(tiles.setAccountImplementation, (address(this))),
            abi.encodeCall(tiles.transferOwnership, (bob)),
            abi.encodeCall(tiles.licence, ())
        ];
        vm.deal(SAFE, 1 ether);
        for (uint256 i; i < calls.length; ++i) {
            address target = i < 4 ? address(paper) : address(tiles);
            vm.prank(SAFE);
            (bool ok,) = target.call{ value: 1 }(calls[i]);
            assertFalse(ok, "a nonpayable function kept ETH");
            vm.prank(SAFE);
            (ok,) = target.call(calls[i]);
            assertTrue(ok, "the same call without ETH must be valid");
        }
        assertEq(address(paper).balance + address(tiles).balance, 0);
    }
}

contract ForcingReceiver is IERC721Receiver {
    constructor() payable { }

    function onERC721Received(address, address, uint256, bytes calldata) external returns (bytes4) {
        new ForceSend{ value: address(this).balance }(msg.sender);
        return IERC721Receiver.onERC721Received.selector;
    }
}

// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { EinTest } from "../helpers/Fixtures.sol";
import { EinPaperProofNFT } from "../../src/EinPaperProofNFT.sol";
import { IEinPaperProofNFT } from "../../src/interfaces/IEin.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";

/// @dev A root is mintable only with the payload the owner (House Safe) registered for it. These tests
/// cover the pre-mint / front-run of a published root and every way of deviating from the registration.
contract RegistrationTest is EinTest {
    // The paper root the brief itself publishes (merkle_sha256), i.e. public before any token exists.
    bytes32 internal constant ROOT = 0x95c14c29f6497714372e28ad8b472e677919e0fb32d3257cd278a3be4c938c4e;
    string internal constant PACK = "ipfs://pack";
    address internal mallory;

    event PaperRegistered(bytes32 indexed merkle, address indexed to, bytes32 commitment);
    event PaperUnregistered(bytes32 indexed merkle);

    function setUp() public override {
        super.setUp();
        mallory = makeAddr("mallory");
        vm.deal(mallory, 100 ether);
    }

    function honest() internal pure returns (IEinPaperProofNFT.Proof memory) {
        return IEinPaperProofNFT.Proof(ROOT, keccak256("lean"), keccak256("tx"), 42, 0);
    }

    function assertNothingMinted() internal view {
        assertEq(paper.totalSupply(), 0);
        assertFalse(paper.merkleMinted(ROOT));
        assertEq(SAFE.balance, 0);
        assertEq(address(paper).balance, 0);
    }

    function test_publishedRootCannotBePreMintedBeforeTheHouseVerifiesIt() public {
        uint256 id = paperId(ROOT);
        IEinPaperProofNFT.Proof memory fake = IEinPaperProofNFT.Proof(ROOT, bytes32(0), bytes32(0), 0, 255);
        vm.expectRevert(abi.encodeWithSelector(EinPaperProofNFT.PaperNotRegistered.selector, ROOT));
        vm.prank(mallory);
        paper.mint{ value: PRICE }(mallory, id, fake, "ipfs://fake", "ipfs://fake-errata");
        // Even the genuine payload is refused until the owner has registered it.
        vm.expectRevert(abi.encodeWithSelector(EinPaperProofNFT.PaperNotRegistered.selector, ROOT));
        vm.prank(alice);
        paper.mint{ value: PRICE }(alice, id, honest(), PACK, "");
        assertNothingMinted();
        assertEq(mallory.balance, 100 ether);
        assertEq(paper.registeredMint(ROOT), bytes32(0));
    }

    function test_frontRunnerCannotTakeOrFalsifyARegisteredRoot() public {
        uint256 id = paperId(ROOT);
        registerPaper(alice, honest(), PACK, "");
        bytes32 registered = commitment(alice, honest(), PACK, "");
        assertEq(paper.registeredMint(ROOT), registered);

        // 1) Copying the honest payload from the mempool but redirecting the token.
        vm.expectRevert(
            abi.encodeWithSelector(
                EinPaperProofNFT.RegistrationMismatch.selector,
                ROOT,
                registered,
                commitment(mallory, honest(), PACK, "")
            )
        );
        vm.prank(mallory);
        paper.mint{ value: PRICE }(mallory, id, honest(), PACK, "");

        // 2) Fake proof fields, pack and errata under the canonical token id.
        IEinPaperProofNFT.Proof memory fake = IEinPaperProofNFT.Proof(ROOT, bytes32(0), bytes32(0), 0, 255);
        vm.expectRevert(
            abi.encodeWithSelector(
                EinPaperProofNFT.RegistrationMismatch.selector,
                ROOT,
                registered,
                commitment(mallory, fake, "ipfs://fake", "ipfs://fake-errata")
            )
        );
        vm.prank(mallory);
        paper.mint{ value: PRICE }(mallory, id, fake, "ipfs://fake", "ipfs://fake-errata");
        assertNothingMinted();

        // 3) Front-running with the exact registered payload only pays the author's mint for them.
        vm.prank(mallory);
        paper.mint{ value: PRICE }(alice, id, honest(), PACK, "");
        assertEq(paper.ownerOf(id), alice);
        assertProof(paper.proofOf(id), honest());
        assertEq(paper.tokenURI(id), PACK);
        assertEq(paper.packURI(id), PACK);
        assertEq(paper.correctionsURI(id), "");
        assertEq(paper.balanceOf(mallory), 0);
        assertEq(SAFE.balance, PRICE);
        assertEq(mallory.balance, 100 ether - PRICE);
        assertEq(address(paper).balance, 0);

        // The author's own, now late, transaction is the ordinary duplicate.
        vm.expectRevert(abi.encodeWithSelector(EinPaperProofNFT.DuplicateMerkle.selector, ROOT));
        vm.prank(alice);
        paper.mint{ value: PRICE }(alice, id, honest(), PACK, "");
        assertEq(paper.registeredMint(ROOT), registered);
    }

    function test_everyRegisteredFieldIsBinding() public {
        uint256 id = paperId(ROOT);
        registerPaper(alice, honest(), PACK, "ipfs://errata");
        IEinPaperProofNFT.Proof[4] memory forged = [honest(), honest(), honest(), honest()];
        forged[0].lean = bytes32(uint256(forged[0].lean) ^ 1);
        forged[1].imdTx = bytes32(uint256(forged[1].imdTx) ^ 1);
        forged[2].theorems = 43;
        forged[3].axiomClass = 1;
        for (uint256 i; i < forged.length; ++i) {
            vm.expectPartialRevert(EinPaperProofNFT.RegistrationMismatch.selector);
            vm.prank(alice);
            paper.mint{ value: PRICE }(alice, id, forged[i], PACK, "ipfs://errata");
        }
        vm.expectPartialRevert(EinPaperProofNFT.RegistrationMismatch.selector);
        vm.prank(alice);
        paper.mint{ value: PRICE }(bob, id, honest(), PACK, "ipfs://errata");
        vm.expectPartialRevert(EinPaperProofNFT.RegistrationMismatch.selector);
        vm.prank(alice);
        paper.mint{ value: PRICE }(alice, id, honest(), "ipfs://pack2", "ipfs://errata");
        vm.expectPartialRevert(EinPaperProofNFT.RegistrationMismatch.selector);
        vm.prank(alice);
        paper.mint{ value: PRICE }(alice, id, honest(), PACK, "");
        // The URIs are hashed separately, so shifting bytes between them is a different payload.
        vm.expectPartialRevert(EinPaperProofNFT.RegistrationMismatch.selector);
        vm.prank(alice);
        paper.mint{ value: PRICE }(alice, id, honest(), "ipfs://packipfs:", "//errata");
        assertNothingMinted();
        assertEq(alice.balance, 100 ether);

        vm.prank(alice);
        paper.mint{ value: PRICE }(alice, id, honest(), PACK, "ipfs://errata");
        assertEq(paper.correctionsURI(id), "ipfs://errata");
        assertEq(paper.totalSupply(), 1);
    }

    function test_onlyOwnerRegistersAndEventCarriesTheCommitment() public {
        address[3] memory callers = [alice, mallory, address(this)];
        for (uint256 i; i < callers.length; ++i) {
            vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, callers[i]));
            vm.prank(callers[i]);
            paper.registerPaper(callers[i], honest(), PACK, "");
            vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, callers[i]));
            vm.prank(callers[i]);
            paper.unregisterPaper(ROOT);
        }
        assertEq(paper.registeredMint(ROOT), bytes32(0));

        bytes32 expected = commitment(alice, honest(), PACK, "");
        assertEq(paper.mintCommitment(alice, honest(), PACK, ""), expected);
        vm.expectEmit(true, true, false, true, address(paper));
        emit PaperRegistered(ROOT, alice, expected);
        vm.prank(SAFE);
        paper.registerPaper(alice, honest(), PACK, "");
        assertEq(paper.registeredMint(ROOT), expected);
        // Registering is not minting: no token, no supply, no fee.
        assertNothingMinted();
    }

    function test_registrationCanBeReplacedOrWithdrawnOnlyBeforeMint() public {
        uint256 id = paperId(ROOT);
        vm.expectRevert(abi.encodeWithSelector(EinPaperProofNFT.PaperNotRegistered.selector, ROOT));
        vm.prank(SAFE);
        paper.unregisterPaper(ROOT);

        // A registration made in error (wrong recipient) is replaced; the old payload stops working.
        registerPaper(bob, honest(), PACK, "");
        registerPaper(alice, honest(), PACK, "");
        vm.expectPartialRevert(EinPaperProofNFT.RegistrationMismatch.selector);
        vm.prank(bob);
        paper.mint{ value: PRICE }(bob, id, honest(), PACK, "");

        vm.expectEmit(true, false, false, true, address(paper));
        emit PaperUnregistered(ROOT);
        vm.prank(SAFE);
        paper.unregisterPaper(ROOT);
        assertEq(paper.registeredMint(ROOT), bytes32(0));
        vm.expectRevert(abi.encodeWithSelector(EinPaperProofNFT.PaperNotRegistered.selector, ROOT));
        vm.prank(alice);
        paper.mint{ value: PRICE }(alice, id, honest(), PACK, "");
        assertNothingMinted();

        registerPaper(alice, honest(), PACK, "");
        vm.prank(alice);
        paper.mint{ value: PRICE }(alice, id, honest(), PACK, "");

        // After mint the record is final, for the owner too.
        IEinPaperProofNFT.Proof memory changed = honest();
        changed.axiomClass = 9;
        vm.expectRevert(abi.encodeWithSelector(EinPaperProofNFT.DuplicateMerkle.selector, ROOT));
        vm.prank(SAFE);
        paper.registerPaper(bob, changed, "ipfs://other", "");
        vm.expectRevert(abi.encodeWithSelector(EinPaperProofNFT.DuplicateMerkle.selector, ROOT));
        vm.prank(SAFE);
        paper.unregisterPaper(ROOT);
        assertEq(paper.registeredMint(ROOT), commitment(alice, honest(), PACK, ""));
        assertProof(paper.proofOf(id), honest());
        assertEq(paper.ownerOf(id), alice);
        assertEq(paper.totalSupply(), 1);
    }

    function test_registrationAuthorityFollowsTwoStepOwnership() public {
        vm.prank(SAFE);
        paper.transferOwnership(bob);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, bob));
        vm.prank(bob);
        paper.registerPaper(alice, honest(), PACK, "");
        vm.prank(bob);
        paper.acceptOwnership();
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, SAFE));
        vm.prank(SAFE);
        paper.registerPaper(alice, honest(), PACK, "");
        vm.prank(bob);
        paper.registerPaper(alice, honest(), PACK, "");
        vm.prank(alice);
        paper.mint{ value: PRICE }(alice, paperId(ROOT), honest(), PACK, "");
        assertEq(SAFE.balance, PRICE);
    }

    function testFuzz_mintAcceptsOnlyTheRegisteredPayload(
        address author,
        address other,
        IEinPaperProofNFT.Proof memory p,
        IEinPaperProofNFT.Proof memory q,
        string memory pack,
        string memory errata,
        string memory otherText
    ) public {
        vm.assume(author != address(0) && author.code.length == 0 && uint160(author) > 0xffff);
        q.merkle = p.merkle;
        uint256 id = paperId(p.merkle);
        registerPaper(author, p, pack, errata);
        bytes32 registered = commitment(author, p, pack, errata);

        bytes32[4] memory supplied = [
            commitment(other, p, pack, errata),
            commitment(author, q, pack, errata),
            commitment(author, p, otherText, errata),
            commitment(author, p, pack, otherText)
        ];
        for (uint256 i; i < supplied.length; ++i) {
            if (supplied[i] == registered) continue;
            vm.expectRevert(
                abi.encodeWithSelector(
                    EinPaperProofNFT.RegistrationMismatch.selector, p.merkle, registered, supplied[i]
                )
            );
            vm.prank(mallory);
            if (i == 0) paper.mint{ value: PRICE }(other, id, p, pack, errata);
            else if (i == 1) paper.mint{ value: PRICE }(author, id, q, pack, errata);
            else if (i == 2) paper.mint{ value: PRICE }(author, id, p, otherText, errata);
            else paper.mint{ value: PRICE }(author, id, p, pack, otherText);
        }
        assertEq(paper.totalSupply(), 0);
        assertEq(SAFE.balance, 0);

        vm.prank(mallory);
        paper.mint{ value: PRICE }(author, id, p, pack, errata);
        assertEq(paper.ownerOf(id), author);
        assertProof(paper.proofOf(id), p);
        assertEq(paper.packURI(id), pack);
        assertEq(paper.correctionsURI(id), errata);
        assertEq(paper.registeredMint(p.merkle), registered);
        assertEq(SAFE.balance, PRICE);
        assertEq(address(paper).balance, 0);
    }
}

// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { EinTest, RejectNFT } from "../helpers/Fixtures.sol";
import { EinPaperProofNFT } from "../../src/EinPaperProofNFT.sol";
import { EinNonCustodial721 } from "../../src/base/EinNonCustodial721.sol";
import { IEinPaperProofNFT } from "../../src/interfaces/IEin.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { IERC721Errors } from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";

contract PaperTest is EinTest {
    bytes32 internal constant ROOT = keccak256("paper fixture");

    function test_initialStateAndInterfaceMint() public {
        assertEq(paper.name(), "EIN Paper Proof");
        assertEq(paper.symbol(), "EINP");
        assertEq(paper.totalSupply(), 0);
        assertEq(paper.owner(), SAFE);
        assertEq(paper.treasury(), SAFE);
        assertEq(paper.mintPrice(), PRICE);
        assertEq(paper.pendingOwner(), address(0));
        assertEq(address(paper).balance, 0);

        uint256 id = paperId(ROOT);
        registerPaper(alice, proof(ROOT), "ipfs://pack", "");
        vm.prank(alice);
        IEinPaperProofNFT(address(paper)).mint{ value: PRICE }(alice, id, proof(ROOT), "ipfs://pack", "");
        assertEq(paper.ownerOf(id), alice);
        assertEq(paper.totalSupply(), 1);
        assertEq(paper.balanceOf(alice), 1);
        assertTrue(paper.merkleMinted(ROOT));
        assertProof(paper.proofOf(id), proof(ROOT));
        assertEq(paper.packURI(id), "ipfs://pack");
        assertEq(paper.tokenURI(id), "ipfs://pack");
        assertEq(paper.correctionsURI(id), "");
        assertEq(SAFE.balance, PRICE);
        assertEq(address(paper).balance, 0);
    }

    function test_wrongIdFailsBeforeAnyStateOrPaymentChanges() public {
        uint256 expected = paperId(ROOT);
        uint256 wrong = expected ^ 1;
        vm.expectRevert(abi.encodeWithSelector(EinPaperProofNFT.TokenIdMismatch.selector, expected, wrong));
        vm.prank(alice);
        paper.mint{ value: PRICE }(alice, wrong, proof(ROOT), "pack", "");
        assertFalse(paper.merkleMinted(ROOT));
        assertEq(paper.totalSupply(), 0);
        assertEq(SAFE.balance, 0);
    }

    function test_duplicateRootCannotBeReissuedWithDifferentProofOrRecipient() public {
        uint256 id = mintPaper(alice, ROOT);
        IEinPaperProofNFT.Proof memory changed = proof(ROOT);
        changed.lean = bytes32(uint256(999));
        changed.imdTx = bytes32(uint256(888));
        changed.theorems = type(uint32).max;
        changed.axiomClass = type(uint8).max;
        vm.expectRevert(abi.encodeWithSelector(EinPaperProofNFT.DuplicateMerkle.selector, ROOT));
        vm.prank(bob);
        paper.mint{ value: PRICE }(bob, id, changed, "replacement", "replacement");
        assertProof(paper.proofOf(id), proof(ROOT));
        assertEq(paper.ownerOf(id), alice);
        assertEq(paper.packURI(id), "ipfs://pack-fixture");
        assertEq(paper.totalSupply(), 1);
        assertEq(SAFE.balance, PRICE);
    }

    function test_correctionsOnlyOwnerEmitsMetadataUpdateWithoutChangingProof() public {
        uint256 id = mintPaper(alice, ROOT);
        vm.prank(alice);
        paper.approve(operator, id);
        address[3] memory callers = [alice, operator, bob];
        for (uint256 i; i < callers.length; ++i) {
            vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, callers[i]));
            vm.prank(callers[i]);
            paper.setCorrectionsURI(id, "unauthorized");
        }
        vm.expectEmit(false, false, false, true, address(paper));
        emit MetadataUpdate(id);
        vm.prank(SAFE);
        paper.setCorrectionsURI(id, "ipfs://corrected");
        assertEq(paper.correctionsURI(id), "ipfs://corrected");
        assertProof(paper.proofOf(id), proof(ROOT));
        assertEq(paper.packURI(id), "ipfs://pack-fixture");

        vm.prank(SAFE);
        paper.setCorrectionsURI(id, "");
        assertEq(paper.correctionsURI(id), "");
        vm.prank(alice);
        paper.transferFrom(alice, bob, id);
        assertProof(paper.proofOf(id), proof(ROOT));
        assertEq(paper.packURI(id), "ipfs://pack-fixture");
    }

    function test_twoStepOwnershipMovesCorrectionsAuthorityButNotTreasury() public {
        uint256 id = mintPaper(alice, ROOT);
        vm.prank(SAFE);
        paper.transferOwnership(bob);
        assertEq(paper.owner(), SAFE);
        assertEq(paper.pendingOwner(), bob);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        vm.prank(alice);
        paper.acceptOwnership();
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, bob));
        vm.prank(bob);
        paper.setCorrectionsURI(id, "premature");
        vm.prank(bob);
        paper.acceptOwnership();
        assertEq(paper.owner(), bob);
        assertEq(paper.pendingOwner(), address(0));
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, SAFE));
        vm.prank(SAFE);
        paper.setCorrectionsURI(id, "old owner");
        vm.prank(bob);
        paper.setCorrectionsURI(id, "new owner");
        assertEq(paper.correctionsURI(id), "new owner");
        assertEq(paper.treasury(), SAFE);
        (address receiver,) = paper.royaltyInfo(id, 1 ether);
        assertEq(receiver, SAFE);
        mintPaper(alice, keccak256("next"));
        assertEq(SAFE.balance, 2 * PRICE);
    }

    function test_cancelPendingOwnershipAndDisallowRenunciation() public {
        vm.prank(SAFE);
        paper.transferOwnership(bob);
        vm.prank(SAFE);
        paper.transferOwnership(address(0));
        assertEq(paper.pendingOwner(), address(0));
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, bob));
        vm.prank(bob);
        paper.acceptOwnership();
        vm.expectRevert(EinNonCustodial721.OwnershipRenunciationDisabled.selector);
        vm.prank(SAFE);
        paper.renounceOwnership();
    }

    function test_nonexistentProofAndMetadataRevert() public {
        uint256 id = paperId(ROOT);
        bytes memory reason = abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, id);
        vm.expectRevert(reason);
        paper.proofOf(id);
        vm.expectRevert(reason);
        paper.packURI(id);
        vm.expectRevert(reason);
        paper.correctionsURI(id);
        vm.expectRevert(reason);
        paper.tokenURI(id);
        vm.expectRevert(reason);
        vm.prank(SAFE);
        paper.setCorrectionsURI(id, "missing");
    }

    function test_zeroRecipientCannotBeRegisteredOrMinted() public {
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(0)));
        vm.prank(SAFE);
        paper.registerPaper(address(0), proof(ROOT), "pack", "errata");
        assertEq(paper.registeredMint(ROOT), bytes32(0));
        registerPaper(alice, proof(ROOT), "pack", "errata");
        vm.expectRevert(
            abi.encodeWithSelector(
                EinPaperProofNFT.RegistrationMismatch.selector,
                ROOT,
                commitment(alice, proof(ROOT), "pack", "errata"),
                commitment(address(0), proof(ROOT), "pack", "errata")
            )
        );
        vm.prank(alice);
        paper.mint{ value: PRICE }(address(0), paperId(ROOT), proof(ROOT), "pack", "errata");
        assertEq(paper.totalSupply(), 0);
        assertFalse(paper.merkleMinted(ROOT));
        assertEq(SAFE.balance, 0);
        assertEq(address(paper).balance, 0);
    }

    function test_rejectedNFTCallbackRollsBackProofAndPayment() public {
        RejectNFT receiver = new RejectNFT();
        registerPaper(address(receiver), proof(ROOT), "pack", "errata");
        vm.expectRevert(
            abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(receiver))
        );
        vm.prank(alice);
        paper.mint{ value: PRICE }(address(receiver), paperId(ROOT), proof(ROOT), "pack", "errata");
        assertFalse(paper.merkleMinted(ROOT));
        assertEq(paper.totalSupply(), 0);
        assertEq(SAFE.balance, 0);
        assertEq(alice.balance, 100 ether);
    }

    function test_zeroPriceAndOpaquePayloadAreSupported() public {
        EinPaperProofNFT freePaper = new EinPaperProofNFT(SAFE, SAFE, 0);
        IEinPaperProofNFT.Proof memory p;
        vm.prank(SAFE);
        freePaper.registerPaper(alice, p, "", "");
        freePaper.mint(alice, paperId(p.merkle), p, "", "");
        assertProof(freePaper.proofOf(paperId(p.merkle)), p);
        assertEq(freePaper.totalSupply(), 1);
        assertEq(address(freePaper).balance, 0);
        assertEq(SAFE.balance, 0);
    }
}

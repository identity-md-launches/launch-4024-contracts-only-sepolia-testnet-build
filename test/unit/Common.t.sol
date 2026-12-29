// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { EinTest } from "../helpers/Fixtures.sol";
import { EinNonCustodial721 } from "../../src/base/EinNonCustodial721.sol";
import { EinPaperProofNFT } from "../../src/EinPaperProofNFT.sol";
import { EinTileBaseV2 } from "../../src/EinTileBaseV2.sol";
import { IEinPaperProofNFT, IEinTileBaseV2 } from "../../src/interfaces/IEin.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { IERC721Errors } from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";

contract CommonTest is EinTest {
    function test_supportedInterfacesAndExactLicence() public view {
        EinNonCustodial721[2] memory collections = [EinNonCustodial721(paper), EinNonCustodial721(tiles)];
        bytes4[5] memory ids = [bytes4(0x01ffc9a7), 0x80ac58cd, 0x5b5e139f, 0x2a55205a, 0x49064906];
        for (uint256 i; i < collections.length; ++i) {
            for (uint256 j; j < ids.length; ++j) {
                assertTrue(collections[i].supportsInterface(ids[j]));
            }
            assertFalse(collections[i].supportsInterface(0xffffffff));
            assertEq(collections[i].licence(), "CC BY-NC 4.0; commercial licensing on application");
        }
        assertTrue(paper.supportsInterface(type(IEinPaperProofNFT).interfaceId));
        assertTrue(tiles.supportsInterface(type(IEinTileBaseV2).interfaceId));
    }

    function test_royaltyExtremeValuesAndRounding() public view {
        uint256[8] memory prices = [uint256(0), 1, 49, 50, 51, 10_000, 1 ether, type(uint256).max];
        for (uint256 i; i < prices.length; ++i) {
            (address pReceiver, uint256 pRoyalty) = paper.royaltyInfo(123, prices[i]);
            (address tReceiver, uint256 tRoyalty) = tiles.royaltyInfo(999, prices[i]);
            assertEq(pReceiver, SAFE);
            assertEq(tReceiver, SAFE);
            assertEq(pRoyalty, prices[i] / 50);
            assertEq(tRoyalty, prices[i] / 50);
        }
    }

    function test_constructorRejectsZeroOwnerOrTreasury() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
        new EinPaperProofNFT(address(0), SAFE, PRICE);
        vm.expectRevert(EinNonCustodial721.InvalidTreasury.selector);
        new EinPaperProofNFT(SAFE, address(0), PRICE);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
        new EinTileBaseV2(address(0), SAFE, PRICE);
        vm.expectRevert(EinNonCustodial721.InvalidTreasury.selector);
        new EinTileBaseV2(SAFE, address(0), PRICE);
    }

    function test_receiveAndFallbackAlwaysRevertIncludingZeroValue() public {
        address[2] memory targets = [address(paper), address(tiles)];
        for (uint256 i; i < targets.length; ++i) {
            for (uint256 value; value < 2; ++value) {
                (bool ok, bytes memory reason) = targets[i].call{ value: value }("");
                assertFalse(ok);
                assertEq(reason, abi.encodeWithSelector(EinNonCustodial721.DirectPaymentRejected.selector));
                (ok, reason) = targets[i].call{ value: value }(hex"deadbeef");
                assertFalse(ok);
                assertEq(reason, abi.encodeWithSelector(EinNonCustodial721.DirectPaymentRejected.selector));
                assertEq(targets[i].balance, 0);
            }
        }
    }

    function test_holderFlagsDefaultFalseAndClearOnTransfersIncludingSelfTransfer() public {
        uint256[2] memory ids = [mintPaper(alice, keccak256("flags")), mintTile(alice, 55)];
        EinNonCustodial721[2] memory collections = [EinNonCustodial721(paper), EinNonCustodial721(tiles)];
        for (uint256 i; i < collections.length; ++i) {
            EinNonCustodial721 nft = collections[i];
            uint256 id = ids[i];
            assertFalse(nft.consent(id));
            assertFalse(nft.governance(id));
            vm.startPrank(alice);
            nft.setConsent(id, true);
            nft.setGovernance(id, true);
            nft.approve(operator, id);
            vm.stopPrank();
            assertTrue(nft.consent(id));
            assertTrue(nft.governance(id));
            vm.expectRevert(abi.encodeWithSelector(EinNonCustodial721.NotTokenHolder.selector, id, operator));
            vm.prank(operator);
            nft.setConsent(id, false);
            vm.expectRevert(abi.encodeWithSelector(EinNonCustodial721.NotTokenHolder.selector, id, SAFE));
            vm.prank(SAFE);
            nft.setGovernance(id, false);
            vm.prank(operator);
            nft.transferFrom(alice, bob, id);
            assertFalse(nft.consent(id));
            assertFalse(nft.governance(id));
            assertEq(nft.getApproved(id), address(0));
            vm.startPrank(bob);
            nft.setConsent(id, true);
            nft.setGovernance(id, true);
            nft.transferFrom(bob, bob, id);
            vm.stopPrank();
            assertFalse(nft.consent(id));
            assertFalse(nft.governance(id));
            vm.startPrank(bob);
            nft.setConsent(id, true);
            nft.setGovernance(id, true);
            nft.setConsent(id, false);
            nft.setGovernance(id, false);
            vm.stopPrank();
            assertFalse(nft.consent(id));
            assertFalse(nft.governance(id));
        }
    }

    function test_failedTransferDoesNotClearFlags() public {
        uint256 id = mintTile(alice, 10);
        vm.prank(alice);
        tiles.setConsent(id, true);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InsufficientApproval.selector, bob, id));
        vm.prank(bob);
        tiles.transferFrom(alice, bob, id);
        assertTrue(tiles.consent(id));
        assertEq(tiles.ownerOf(id), alice);
    }

    function test_flagsRequireExistingTokens() public {
        bytes memory missing = abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 1);
        vm.expectRevert(missing);
        tiles.consent(1);
        vm.expectRevert(missing);
        tiles.governance(1);
        vm.expectRevert(missing);
        tiles.setConsent(1, true);
        vm.expectRevert(missing);
        tiles.setGovernance(1, true);
    }

    function test_unauthorizedTransferOwnershipAndAccept() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        vm.prank(alice);
        tiles.transferOwnership(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, bob));
        vm.prank(bob);
        tiles.acceptOwnership();
        assertEq(tiles.owner(), SAFE);
    }
}

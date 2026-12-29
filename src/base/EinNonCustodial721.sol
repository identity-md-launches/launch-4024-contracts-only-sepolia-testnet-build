// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { ERC721 } from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import { ERC2981 } from "@openzeppelin/contracts/token/common/ERC2981.sol";
import { IERC4906 } from "@openzeppelin/contracts/interfaces/IERC4906.sol";
import { IERC165 } from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { Ownable2Step } from "@openzeppelin/contracts/access/Ownable2Step.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Shared fixed economics and explicit holder consent for the two EIN collections.
abstract contract EinNonCustodial721 is ERC721, ERC2981, IERC4906, Ownable2Step, ReentrancyGuard {
    uint96 public constant ROYALTY_BPS = 200;
    uint256 public constant ROYALTY_DENOMINATOR = 10_000;

    address private immutable _treasury;
    uint256 private immutable _mintPrice;
    mapping(uint256 tokenId => uint8) private _flags;

    error InvalidTreasury();
    error IncorrectPayment(uint256 expected, uint256 actual);
    error TreasuryPaymentFailed();
    error UnexpectedBalance();
    error DirectPaymentRejected();
    error NotTokenHolder(uint256 tokenId, address caller);
    error OwnershipRenunciationDisabled();

    event HolderFlagsUpdated(uint256 indexed tokenId, bool consent, bool governance);

    constructor(string memory name_, string memory symbol_, address owner_, address treasury_, uint256 price_)
        ERC721(name_, symbol_)
        Ownable(owner_)
    {
        if (treasury_ == address(0)) revert InvalidTreasury();
        _treasury = treasury_;
        _mintPrice = price_;
        _setDefaultRoyalty(treasury_, ROYALTY_BPS);
    }

    function treasury() public view virtual returns (address) {
        return _treasury;
    }

    function mintPrice() public view virtual returns (uint256) {
        return _mintPrice;
    }

    function licence() public pure virtual returns (string memory) {
        return "CC BY-NC 4.0; commercial licensing on application";
    }

    /// @dev OZ ERC2981's ordinary multiply-before-divide can overflow at extreme sale prices.
    /// Math.mulDiv preserves the exact floor(200 * salePrice / 10000) over the full uint256 range.
    function royaltyInfo(uint256, uint256 salePrice) public view override returns (address, uint256) {
        return (_treasury, Math.mulDiv(salePrice, ROYALTY_BPS, ROYALTY_DENOMINATOR));
    }

    function supportsInterface(bytes4 interfaceId)
        public
        view
        virtual
        override(ERC721, ERC2981, IERC165)
        returns (bool)
    {
        // ERC-4906 explicitly assigns this ID; type(IERC4906).interfaceId is not the assigned ID.
        return interfaceId == 0x49064906 || super.supportsInterface(interfaceId);
    }

    function consent(uint256 tokenId) public view returns (bool) {
        _requireOwned(tokenId);
        return _flags[tokenId] & 1 != 0;
    }

    function governance(uint256 tokenId) public view returns (bool) {
        _requireOwned(tokenId);
        return _flags[tokenId] & 2 != 0;
    }

    function setConsent(uint256 tokenId, bool enabled) external {
        _requireHolder(tokenId);
        _flags[tokenId] = enabled ? _flags[tokenId] | 1 : _flags[tokenId] & ~uint8(1);
        _emitFlags(tokenId);
    }

    function setGovernance(uint256 tokenId, bool enabled) external {
        _requireHolder(tokenId);
        _flags[tokenId] = enabled ? _flags[tokenId] | 2 : _flags[tokenId] & ~uint8(2);
        _emitFlags(tokenId);
    }

    /// @notice Two-step transfer remains available. Renunciation would strand corrections/configuration.
    function renounceOwnership() public view override onlyOwner {
        revert OwnershipRenunciationDisabled();
    }

    receive() external payable {
        revert DirectPaymentRejected();
    }

    fallback() external payable {
        revert DirectPaymentRejected();
    }

    function _checkPayment() internal view {
        if (msg.value != _mintPrice) revert IncorrectPayment(_mintPrice, msg.value);
    }

    /// @dev Called last, inside a nonReentrant operation. Forward the entire balance, including ETH
    /// forcibly sent outside receive/fallback. A treasury that sends ETH back makes the operation revert.
    /// This is not an admin sweep: there is no standalone withdrawal or configurable beneficiary.
    function _forwardPayment() internal {
        uint256 amount = address(this).balance;
        if (amount != 0) {
            (bool success,) = payable(_treasury).call{ value: amount }("");
            if (!success) revert TreasuryPaymentFailed();
        }
        if (address(this).balance != 0) revert UnexpectedBalance();
    }

    function _requireHolder(uint256 tokenId) internal view returns (address holder) {
        holder = _requireOwned(tokenId);
        if (_msgSender() != holder) revert NotTokenHolder(tokenId, _msgSender());
    }

    function _update(address to, uint256 tokenId, address auth) internal override returns (address from) {
        from = super._update(to, tokenId, auth);
        if (_flags[tokenId] != 0) {
            delete _flags[tokenId];
            _emitFlags(tokenId);
        }
    }

    function _emitFlags(uint256 tokenId) private {
        emit HolderFlagsUpdated(tokenId, _flags[tokenId] & 1 != 0, _flags[tokenId] & 2 != 0);
        emit MetadataUpdate(tokenId);
    }
}


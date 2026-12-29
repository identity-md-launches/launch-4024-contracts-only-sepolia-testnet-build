// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { EinNonCustodial721 } from "./base/EinNonCustodial721.sol";
import { IEinPaperProofNFT } from "./interfaces/IEin.sol";

/// @notice Immutable paper commitments with an owner-maintained corrections pointer.
/// @dev Proofs are supplied by the minter. This contract does not attest off-chain proof validity.
contract EinPaperProofNFT is EinNonCustodial721, IEinPaperProofNFT {
    uint256 public totalSupply;
    mapping(bytes32 merkle => bool) public merkleMinted;
    mapping(uint256 tokenId => Proof) private _proofs;
    mapping(uint256 tokenId => string) private _packURIs;
    mapping(uint256 tokenId => string) private _correctionsURIs;

    error TokenIdMismatch(uint256 expected, uint256 actual);
    error DuplicateMerkle(bytes32 merkle);

    event PaperMinted(uint256 indexed tokenId, bytes32 indexed merkle, address indexed to);

    constructor(address owner_, address treasury_, uint256 price_)
        EinNonCustodial721("EIN Paper Proof", "EINP", owner_, treasury_, price_)
    { }

    function mint(
        address to,
        uint256 tokenId,
        Proof calldata p,
        string calldata packURI_,
        string calldata correctionsURI_
    ) external payable override nonReentrant {
        _checkPayment();
        uint256 expected = uint256(keccak256(abi.encodePacked(p.merkle)));
        if (tokenId != expected) revert TokenIdMismatch(expected, tokenId);
        if (merkleMinted[p.merkle]) revert DuplicateMerkle(p.merkle);

        merkleMinted[p.merkle] = true;
        _proofs[tokenId] = p;
        _packURIs[tokenId] = packURI_;
        _correctionsURIs[tokenId] = correctionsURI_;
        ++totalSupply;
        emit PaperMinted(tokenId, p.merkle, to);
        _safeMint(to, tokenId);
        _forwardPayment();
    }

    function proofOf(uint256 tokenId) external view override returns (Proof memory) {
        _requireOwned(tokenId);
        return _proofs[tokenId];
    }

    function packURI(uint256 tokenId) public view override returns (string memory) {
        _requireOwned(tokenId);
        return _packURIs[tokenId];
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        return packURI(tokenId);
    }

    function correctionsURI(uint256 tokenId) external view returns (string memory) {
        _requireOwned(tokenId);
        return _correctionsURIs[tokenId];
    }

    function setCorrectionsURI(uint256 tokenId, string calldata uri) external override onlyOwner {
        _requireOwned(tokenId);
        _correctionsURIs[tokenId] = uri;
        emit MetadataUpdate(tokenId);
    }

    function mintPrice() public view override(EinNonCustodial721, IEinPaperProofNFT) returns (uint256) {
        return super.mintPrice();
    }

    function treasury() public view override(EinNonCustodial721, IEinPaperProofNFT) returns (address) {
        return super.treasury();
    }

    function licence() public pure override(EinNonCustodial721, IEinPaperProofNFT) returns (string memory) {
        return super.licence();
    }

    function supportsInterface(bytes4 interfaceId) public view override returns (bool) {
        return interfaceId == type(IEinPaperProofNFT).interfaceId || super.supportsInterface(interfaceId);
    }
}


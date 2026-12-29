// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { EinNonCustodial721 } from "./base/EinNonCustodial721.sol";
import { IEinPaperProofNFT } from "./interfaces/IEin.sol";

/// @notice Immutable paper commitments with an owner-maintained corrections pointer.
/// @dev A root is "verified" once the owner (House Safe) has registered the exact mint payload for it.
/// The payload is still supplied at mint by the minter's wallet (no server key, no signature scheme);
/// mint only accepts the payload the owner registered, so the first caller cannot fix a false record.
/// The contract compares built-in keccak256 commitments and does not itself check Lean proofs.
contract EinPaperProofNFT is EinNonCustodial721, IEinPaperProofNFT {
    uint256 public totalSupply;
    mapping(bytes32 merkle => bool) public merkleMinted;
    /// @notice Commitment to the only (recipient, proof, pack URI, corrections URI) mint accepts for a
    /// root; zero while the root is unverified. Kept after mint as the record of what was verified.
    mapping(bytes32 merkle => bytes32 commitment) public registeredMint;
    mapping(uint256 tokenId => Proof) private _proofs;
    mapping(uint256 tokenId => string) private _packURIs;
    mapping(uint256 tokenId => string) private _correctionsURIs;

    error TokenIdMismatch(uint256 expected, uint256 actual);
    error DuplicateMerkle(bytes32 merkle);
    error PaperNotRegistered(bytes32 merkle);
    error RegistrationMismatch(bytes32 merkle, bytes32 registered, bytes32 supplied);

    event PaperMinted(uint256 indexed tokenId, bytes32 indexed merkle, address indexed to);
    event PaperRegistered(bytes32 indexed merkle, address indexed to, bytes32 commitment);
    event PaperUnregistered(bytes32 indexed merkle);

    constructor(address owner_, address treasury_, uint256 price_)
        EinNonCustodial721("EIN Paper Proof", "EINP", owner_, treasury_, price_)
    { }

    /// @notice Owner-only: record the one mint payload this collection accepts for `p.merkle`.
    /// May be replaced or withdrawn (unregisterPaper) until the root is minted, never afterwards.
    function registerPaper(
        address to,
        Proof calldata p,
        string calldata packURI_,
        string calldata correctionsURI_
    ) external onlyOwner {
        if (merkleMinted[p.merkle]) revert DuplicateMerkle(p.merkle);
        if (to == address(0)) revert ERC721InvalidReceiver(address(0));
        bytes32 commitment = mintCommitment(to, p, packURI_, correctionsURI_);
        registeredMint[p.merkle] = commitment;
        emit PaperRegistered(p.merkle, to, commitment);
    }

    /// @notice Owner-only: withdraw an unminted root's registration (e.g. one registered in error).
    function unregisterPaper(bytes32 merkle) external onlyOwner {
        if (merkleMinted[merkle]) revert DuplicateMerkle(merkle);
        if (registeredMint[merkle] == bytes32(0)) revert PaperNotRegistered(merkle);
        delete registeredMint[merkle];
        emit PaperUnregistered(merkle);
    }

    /// @notice The commitment registerPaper stores and mint recomputes. abi.encode of static words and
    /// the two URI hashes: no packed encoding of adjacent dynamic values.
    function mintCommitment(
        address to,
        Proof calldata p,
        string calldata packURI_,
        string calldata correctionsURI_
    ) public pure returns (bytes32) {
        return keccak256(abi.encode(to, p, keccak256(bytes(packURI_)), keccak256(bytes(correctionsURI_))));
    }

    /// @notice Anyone may pay for the mint, but only with the registered payload: the token goes to the
    /// registered recipient and records the registered proof, pack URI and initial corrections URI.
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
        bytes32 registered = registeredMint[p.merkle];
        if (registered == bytes32(0)) revert PaperNotRegistered(p.merkle);
        bytes32 supplied = mintCommitment(to, p, packURI_, correctionsURI_);
        if (supplied != registered) revert RegistrationMismatch(p.merkle, registered, supplied);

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


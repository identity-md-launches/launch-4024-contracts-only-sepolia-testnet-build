// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { ModalTreasury, ForceSend } from "./AcceptanceBase.sol";
import { EinNonCustodial721 } from "../../src/base/EinNonCustodial721.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { IERC721Errors } from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";

/// @dev Shared model of one collection. Every action sends an arbitrary call and lists the rules it breaks,
/// from the specification alone. No broken rule: it must succeed. One: it must revert with that rule's
/// error. Several: it must revert. The first disagreement is kept in `violation`.
abstract contract ModelBase is Test {
    uint256 internal constant PRICE = 0.005 ether;
    EinNonCustodial721 public immutable collection;
    ModalTreasury public immutable treasury;
    address[5] public actors; // 0..3 wallets, 4 a contract that is not an ERC-721 receiver

    address public owner;
    address public pendingOwner;
    ModalTreasury.Mode public mode;
    uint256 public idle; // ETH forced in and not yet forwarded
    uint256 public earned; // what the treasury must hold
    uint256 public supply;
    mapping(uint256 id => address) public holderOf;
    mapping(uint256 id => uint8) public flagsOf;
    string public violation;
    uint256 public accepted;
    uint256 public refused;

    uint256 private _faults;
    bytes4 private _fault;

    constructor(EinNonCustodial721 collection_, address owner_) {
        collection = collection_;
        treasury = ModalTreasury(payable(collection_.treasury()));
        owner = owner_;
        for (uint256 i; i < 4; ++i) {
            actors[i] = makeAddr(string.concat("model-actor-", vm.toString(i)));
        }
        actors[4] = address(new NotAReceiver());
        for (uint256 i; i < 5; ++i) {
            vm.deal(actors[i], 1e30);
        }
        vm.deal(owner_, 1e30);
    }

    function _actor(uint256 seed) internal view returns (address) {
        return actors[seed % 5];
    }

    function _rule(bool broken, bytes4 reason) internal {
        if (!broken) return;
        ++_faults;
        _fault = reason;
    }

    function _call(address caller, uint256 value, bytes memory data) internal returns (bool ok) {
        bytes memory result;
        vm.prank(caller);
        (ok, result) = address(collection).call{ value: value }(data);
        if (ok != (_faults == 0)) {
            _violate(ok ? "a forbidden call succeeded" : "a permitted call reverted", data);
        } else if (_faults == 1 && bytes4(result) != _fault) {
            _violate("wrong error", data);
        }
        ok ? ++accepted : ++refused;
        _faults = 0;
    }

    function _violate(string memory what, bytes memory data) private {
        if (bytes(violation).length == 0) violation = string.concat(what, ": ", vm.toString(data));
    }

    function _paymentRules(uint256 value) internal {
        _rule(value != PRICE, EinNonCustodial721.IncorrectPayment.selector);
        _rule(mode == ModalTreasury.Mode.Refuse, EinNonCustodial721.TreasuryPaymentFailed.selector);
        _rule(mode == ModalTreasury.Mode.PushBack, EinNonCustodial721.UnexpectedBalance.selector);
    }

    function _paid() internal {
        earned += PRICE + idle;
        idle = 0;
    }

    /// @dev Exact three times in four; otherwise off by one, zero or double.
    function _value(uint256 seed) internal pure returns (uint256) {
        if (seed % 4 != 0) return PRICE;
        uint256[4] memory wrong = [uint256(0), PRICE - 1, PRICE + 1, 2 * PRICE];
        return wrong[(seed / 4) % 4];
    }

    // ---- actions both collections share ----

    function setTreasuryMode(uint256 seed) external {
        // Mostly healthy, so campaigns make progress.
        mode = seed % 6 == 0
            ? ModalTreasury.Mode.Refuse
            : seed % 6 == 1 ? ModalTreasury.Mode.PushBack : ModalTreasury.Mode.Accept;
        treasury.setMode(mode);
    }

    function forceEther(uint64 amount) external {
        vm.deal(address(this), amount);
        new ForceSend{ value: amount }(address(collection));
        idle += amount;
    }

    function sendEther(uint256 callerSeed, uint64 amount, bytes4 selector, bool bare) external {
        bytes memory data = bare ? bytes("") : bytes.concat(bytes4(uint32(selector) | 0xff000000), bytes32(0));
        _rule(true, EinNonCustodial721.DirectPaymentRejected.selector);
        _call(_actor(callerSeed), amount, data);
    }

    function handOver(uint256 callerSeed, uint256 toSeed, bool asOwner, uint8 kind) external {
        address caller = asOwner ? owner : _actor(callerSeed);
        bytes4 denied = Ownable.OwnableUnauthorizedAccount.selector;
        if (kind % 4 == 0) {
            address next = toSeed % 6 == 5 ? address(0) : _actor(toSeed);
            _rule(caller != owner, denied);
            if (_call(caller, 0, abi.encodeCall(collection.transferOwnership, (next)))) pendingOwner = next;
        } else if (kind % 4 == 1) {
            _rule(true, caller == owner ? EinNonCustodial721.OwnershipRenunciationDisabled.selector : denied);
            _call(caller, 0, abi.encodeCall(collection.renounceOwnership, ()));
        } else {
            if (pendingOwner != address(0) && kind % 4 == 2) caller = pendingOwner;
            _rule(caller != pendingOwner, denied);
            if (_call(caller, 0, abi.encodeCall(collection.acceptOwnership, ()))) {
                owner = caller;
                pendingOwner = address(0);
            }
        }
    }

    function transfer(uint256 callerSeed, uint256 idSeed, uint256 toSeed, bool byHolder, bool safe) external {
        uint256 id = _anyId(idSeed);
        address holder = holderOf[id];
        address caller = byHolder && holder != address(0) ? holder : _actor(callerSeed);
        address to = _actor(toSeed);
        // Nobody is ever approved here, so only the holder may move a token.
        if (holder == address(0)) {
            _rule(true, IERC721Errors.ERC721NonexistentToken.selector);
        } else {
            _rule(caller != holder, IERC721Errors.ERC721InsufficientApproval.selector);
            _rule(safe && to == actors[4], IERC721Errors.ERC721InvalidReceiver.selector);
        }
        bytes memory data = safe
            ? abi.encodeWithSignature("safeTransferFrom(address,address,uint256)", holder, to, id)
            : abi.encodeCall(collection.transferFrom, (holder, to, id));
        if (_call(caller, 0, data)) {
            holderOf[id] = to;
            flagsOf[id] = 0;
        }
    }

    function setFlag(uint256 callerSeed, uint256 idSeed, bool byHolder, bool which, bool enabled) external {
        uint256 id = _anyId(idSeed);
        address holder = holderOf[id];
        address caller = byHolder && holder != address(0) ? holder : _actor(callerSeed);
        if (holder == address(0)) _rule(true, IERC721Errors.ERC721NonexistentToken.selector);
        else _rule(caller != holder, EinNonCustodial721.NotTokenHolder.selector);
        bytes memory data = which
            ? abi.encodeCall(collection.setConsent, (id, enabled))
            : abi.encodeCall(collection.setGovernance, (id, enabled));
        if (_call(caller, 0, data)) {
            uint8 bit = which ? 1 : 2;
            flagsOf[id] = enabled ? flagsOf[id] | bit : flagsOf[id] & ~bit;
        }
    }

    function _anyId(uint256 seed) internal view virtual returns (uint256);
}

contract NotAReceiver { }

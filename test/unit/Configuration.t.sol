// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { EinTest, TableNeighbours, AccountCodeFixture } from "../helpers/Fixtures.sol";
import { CanonicalRegistry, IRegistryCreate } from "../helpers/CanonicalRegistry.sol";
import { EinTileBaseV2 } from "../../src/EinTileBaseV2.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";

contract ConfigurationTest is EinTest {
    event AccountImplementationConfigured(address indexed implementation, bytes32 codehash);
    event NeighbourResolverConfigured(address indexed resolver, bytes32 codehash);

    function test_onlySafeMayConfigureDependenciesAndOnlyOnce() public {
        AccountCodeFixture implementation = new AccountCodeFixture();
        TableNeighbours resolver = new TableNeighbours();
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        vm.prank(alice);
        tiles.setAccountImplementation(address(implementation));
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        vm.prank(alice);
        tiles.setNeighbourResolver(address(resolver));
        vm.expectEmit(true, false, false, true, address(tiles));
        emit AccountImplementationConfigured(address(implementation), address(implementation).codehash);
        vm.prank(SAFE);
        tiles.setAccountImplementation(address(implementation));
        vm.expectEmit(true, false, false, true, address(tiles));
        emit NeighbourResolverConfigured(address(resolver), address(resolver).codehash);
        vm.prank(SAFE);
        tiles.setNeighbourResolver(address(resolver));
        assertEq(tiles.accountImplementation(), address(implementation));
        assertEq(tiles.accountImplementationCodehash(), address(implementation).codehash);
        assertEq(tiles.neighbourResolver(), address(resolver));
        assertEq(tiles.neighbourResolverCodehash(), address(resolver).codehash);
        vm.expectRevert(EinTileBaseV2.AlreadyConfigured.selector);
        vm.prank(SAFE);
        tiles.setAccountImplementation(address(implementation));
        vm.expectRevert(EinTileBaseV2.AlreadyConfigured.selector);
        vm.prank(SAFE);
        tiles.setNeighbourResolver(address(resolver));
        vm.prank(SAFE);
        tiles.transferOwnership(bob);
        vm.prank(bob);
        tiles.acceptOwnership();
        AccountCodeFixture other = new AccountCodeFixture();
        vm.expectRevert(EinTileBaseV2.AlreadyConfigured.selector);
        vm.prank(bob);
        tiles.setAccountImplementation(address(other));
        vm.expectRevert(EinTileBaseV2.AlreadyConfigured.selector);
        vm.prank(bob);
        tiles.setNeighbourResolver(address(other));
    }

    function test_zeroAndNoCodeConfigurationRejectedWithoutConsumingSlot() public {
        address[2] memory bad = [address(0), alice];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.InvalidDependency.selector, bad[i]));
            vm.prank(SAFE);
            tiles.setAccountImplementation(bad[i]);
            vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.InvalidDependency.selector, bad[i]));
            vm.prank(SAFE);
            tiles.setNeighbourResolver(bad[i]);
        }
        assertEq(tiles.accountImplementation(), address(0));
        assertEq(tiles.neighbourResolver(), address(0));
        AccountCodeFixture implementation = new AccountCodeFixture();
        vm.prank(SAFE);
        tiles.setAccountImplementation(address(implementation));
        installTable();
    }

    function test_accountPredictionRequiresImplementationAndRegistry() public {
        uint256 id = mintTile(alice, 100);
        vm.expectRevert(EinTileBaseV2.AccountNotConfigured.selector);
        tiles.account(id);
        AccountCodeFixture implementation = new AccountCodeFixture();
        vm.prank(SAFE);
        tiles.setAccountImplementation(address(implementation));
        address registry = tiles.ERC6551_REGISTRY();
        assertEq(registry.code.length, 0);
        vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.InvalidDependency.selector, registry));
        tiles.account(id);
        assertEq(tiles.totalSupply(), 1);
        assertEq(address(tiles).balance, 0);
    }

    function test_predictionMatchesCanonicalRegistryAndActualCreate2Deployment() public {
        vm.chainId(11_155_111);
        AccountCodeFixture implementation = new AccountCodeFixture();
        vm.prank(SAFE);
        tiles.setAccountImplementation(address(implementation));
        address registry = tiles.ERC6551_REGISTRY();
        vm.etch(registry, CanonicalRegistry.runtime());
        uint256 first = mintTile(alice, 100);
        uint256 second = mintTile(bob, 101);
        address predicted = tiles.account(first);
        assertEq(
            predicted,
            CanonicalRegistry.predict(registry, address(implementation), block.chainid, address(tiles), first)
        );
        assertEq(predicted.code.length, 0, "prediction should not create an account");
        assertTrue(predicted != tiles.account(second));
        address deployed = IRegistryCreate(registry)
            .createAccount(address(implementation), bytes32(0), block.chainid, address(tiles), first);
        assertEq(deployed, predicted);
        assertEq(deployed.code.length, 173);
        assertEq(
            IRegistryCreate(registry)
                .createAccount(address(implementation), bytes32(0), block.chainid, address(tiles), first),
            predicted
        );
        vm.prank(alice);
        tiles.transferFrom(alice, bob, first);
        assertEq(tiles.account(first), predicted, "ownership transfer must not change the bound address");
        vm.chainId(1);
        assertTrue(tiles.account(first) != predicted, "chain id is part of the binding");
    }

    function test_changedOrRemovedImplementationCodeFailsClosed() public {
        AccountCodeFixture implementation = new AccountCodeFixture();
        vm.prank(SAFE);
        tiles.setAccountImplementation(address(implementation));
        uint256 id = mintTile(alice, 100);
        vm.etch(tiles.ERC6551_REGISTRY(), CanonicalRegistry.runtime());
        vm.etch(address(implementation), hex"00");
        vm.expectRevert(
            abi.encodeWithSelector(EinTileBaseV2.DependencyCodeChanged.selector, address(implementation))
        );
        tiles.account(id);
        vm.etch(address(implementation), hex"");
        vm.expectRevert(
            abi.encodeWithSelector(EinTileBaseV2.DependencyCodeChanged.selector, address(implementation))
        );
        tiles.account(id);
    }

    function test_changedOrRemovedResolverCodeFailsClosed() public {
        TableNeighbours table = installTable();
        table.set(100, 1, true, 201);
        uint256 id = mintTile(alice, 100);
        vm.etch(address(table), hex"00");
        vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.DependencyCodeChanged.selector, address(table)));
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 1, 201);
        vm.etch(address(table), hex"");
        vm.expectRevert(abi.encodeWithSelector(EinTileBaseV2.DependencyCodeChanged.selector, address(table)));
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 1, 201);
        assertEq(tiles.totalSupply(), 1);
        assertFalse(tiles.occupied(201));
    }

    function test_dependencyWithWrongInterfaceFailsClosed() public {
        AccountCodeFixture wrong = new AccountCodeFixture();
        vm.prank(SAFE);
        tiles.setNeighbourResolver(address(wrong));
        uint256 id = mintTile(alice, 100);
        vm.expectRevert(EinTileBaseV2.NeighbourQueryFailed.selector);
        vm.prank(alice);
        tiles.expand{ value: PRICE }(id, 1, 201);
        assertEq(tiles.totalSupply(), 1);
    }
}

// SPDX-License-Identifier: UNLICENSED
pragma solidity =0.8.36;

import "forge-std/console2.sol";

import {VaultConfig} from "../vault/VaultConfig.sol";
import {WiseSovrenNodesDiamond} from "../../src/diamond/vault/WiseSovrenNodesDiamond.sol";

import {AdminFacet} from "../../src/diamond/vault/facets/AdminFacet.sol";
import {BridgeFacet} from "../../src/diamond/vault/facets/BridgeFacet.sol";
import {MoveFacet} from "../../src/diamond/vault/facets/MoveFacet.sol";
import {CohortHookFacet} from "../../src/diamond/vault/facets/pending/CohortHookFacet.sol";

import {WiseSovrenNodesDiamondSelectors} from "./WiseSovrenNodesDiamondSelectors.sol";

/// @notice Replaces four pieces of an already running vault with new deployments: the transfer
/// hook ({CohortHookFacet}) through the vault's 3-day transfer hook timelock, and the routed
/// {BridgeFacet}, {MoveFacet} and {AdminFacet} behind the selectors the vault routes to them today
/// through the diamond's 3-day selector timelock (a selector the vault does not route stays
/// unrouted). The new builds change one rule: while the cohort recorder is switched
/// off after it was armed, a share move that takes stake away from a holder reverts
/// `CohortSyncDisabled`. That covers `transfer`, `transferFrom`, a queue join, `bridgeToVault`,
/// `bridgeToVaultWithReferral` and `moveBetweenVaults`. A bridge arrival (`ccipReceive`) that
/// carries a book and a same chain arrival (`mintFromPeer`) revert the same way, so the carried
/// book is not dropped; the router can deliver a refused bridge message again after the
/// re-arm. Shares that leave the vault's own queue escrow (queue leave, reduce and fill) and a
/// bridge arrival without a book stay open. The disarm itself (`setCohortSyncEnabled(false)`) first resolves a sender the transfer
/// hook still holds parked, so no park survives into the span. A vault that was never armed and
/// an armed vault behave exactly as before. No storage
/// change, no selector change; the LIVE diamond entry contracts are never redeployed and nothing
/// already deployed is modified.
///
/// ONE 3-day clock per vault for all four:
///   `propose()` : deploys the four facets, proposes the hook and proposes the bridge, the move
///                 and the admin selector batch. Refuses a key that is not the vault master, refuses a
///                 vault with no transfer hook installed or with an unrouted bridge, move or
///                 admin group, and refuses to overwrite a pending proposal of any of them unless
///                 `UPGRADE_FORCE_REPROPOSE=true` is set on purpose (a second propose restarts
///                 the clock).
///   `execute()` : after 3 days: installs the hook, flips the selector batches and post-asserts
///                 that the vault points at the proposed hook, that every selector of each group
///                 routes to its one proposed facet, and that nothing is queued. Idempotent
///                 (queuedAt-guarded), re-runnable after partial mining. A cohort hook swap
///                 executes on an armed vault, so no pause and no disarm is needed.
///   `abort()`   : cancels whatever of the four is pending (pre-execute only); the live facets
///                 stay.
///   `status()`  : read-only sanity print for the runbook (no broadcast).
///
/// A later rollback that takes the cohort hook out of a disarmed vault must route the bridge and
/// the move group back to builds without the block in the same round: the two exits read the
/// disarm stamps themselves and stay closed until a re-arm.
///
/// Per-vault invocation (product via VAULT_PRODUCT env, chain via --rpc-url):
///   VAULT_PRODUCT=usdc forge script script/diamond/UpgradeCohortHookDisarmBlock.s.sol --sig "propose()" --rpc-url base --broadcast --verify
///   ... wait 3 days ...
///   VAULT_PRODUCT=usdc forge script script/diamond/UpgradeCohortHookDisarmBlock.s.sol --sig "execute()" --rpc-url base --broadcast
///
/// `propose()` runs with --verify, so the four facets are verified on the explorer in the run
/// that deploys them (on robinhood add
/// `--verifier blockscout --verifier-url https://robinhoodchain.blockscout.com/api`). The other
/// phases deploy nothing.
///
/// Broadcast only after the fork rehearsal on every live chain
/// (`test/diamond/fork/CohortHookDisarmBlockUpgradeFork.t.sol`), which drives this very script.
contract UpgradeCohortHookDisarmBlock is VaultConfig {

    function propose()
        external
    {
        uint256 privKey = vm.envUint(
            "PRIVATE_KEY"
        );

        (
            address diamond,
        ) = _loadVault(
            _networkName()
        );

        _requireKeyIsMaster(
            diamond,
            privKey
        );

        _requireInstalledAndFree(
            diamond
        );

        bytes4[] memory bridgeSels = _routedBridgeSelectors(
            diamond
        );

        bytes4[] memory moveSels = _routedMoveSelectors(
            diamond
        );

        bytes4[] memory adminSels = _routedAdminSelectors(
            diamond
        );

        vm.startBroadcast(
            privKey
        );

        address cohortHookFacet = address(new CohortHookFacet());

        address bridgeFacet = address(new BridgeFacet());

        address moveFacet = address(new MoveFacet());

        address adminFacet = address(new AdminFacet());

        AdminFacet(diamond).proposeTransferHookFacet(
            cohortHookFacet
        );

        WiseSovrenNodesDiamond(payable(diamond)).proposeSelectors(
            bridgeSels,
            bridgeFacet
        );

        WiseSovrenNodesDiamond(payable(diamond)).proposeSelectors(
            moveSels,
            moveFacet
        );

        WiseSovrenNodesDiamond(payable(diamond)).proposeSelectors(
            adminSels,
            adminFacet
        );

        vm.stopBroadcast();

        console2.log(
            "proposed the disarm block round on diamond",
            diamond
        );

        console2.log(
            "  product / network",
            _vaultProduct(),
            _networkName()
        );

        console2.log(
            "  CohortHookFacet",
            cohortHookFacet
        );

        console2.log(
            "  BridgeFacet",
            bridgeFacet
        );

        console2.log(
            "  MoveFacet",
            moveFacet
        );

        console2.log(
            "  AdminFacet",
            adminFacet
        );

        console2.log(
            "earliest execute()",
            block.timestamp + 3 days
        );
    }

    function execute()
        external
    {
        uint256 privKey = vm.envUint(
            "PRIVATE_KEY"
        );

        (
            address diamond,
        ) = _loadVault(
            _networkName()
        );

        WiseSovrenNodesDiamond d = WiseSovrenNodesDiamond(
            payable(diamond)
        );

        bytes4[] memory bridgeSels = _routedBridgeSelectors(
            diamond
        );

        bytes4[] memory moveSels = _routedMoveSelectors(
            diamond
        );

        address proposedHook = d.proposedTransferHookFacet();

        address proposedBridge = d.proposedSelectorFacet(
            bridgeSels[0]
        );

        address proposedMove = d.proposedSelectorFacet(
            moveSels[0]
        );

        bytes4[] memory adminSels = _routedAdminSelectors(
            diamond
        );

        address proposedAdmin = d.proposedSelectorFacet(
            adminSels[0]
        );

        vm.startBroadcast(
            privKey
        );

        if (d.transferHookChangeQueuedAt() > 0) {
            AdminFacet(diamond).executeTransferHookFacetChange();
        } else {
            console2.log(
                "no transfer hook change queued on diamond, nothing to execute",
                diamond
            );
        }

        if (d.selectorChangeQueuedAt(bridgeSels[0]) > 0) {
            d.executeSelectorChanges(
                bridgeSels
            );
        } else {
            console2.log(
                "bridge batch not queued on diamond, nothing to execute",
                diamond
            );
        }

        if (d.selectorChangeQueuedAt(moveSels[0]) > 0) {
            d.executeSelectorChanges(
                moveSels
            );
        } else {
            console2.log(
                "move batch not queued on diamond, nothing to execute",
                diamond
            );
        }

        if (d.selectorChangeQueuedAt(adminSels[0]) > 0) {
            d.executeSelectorChanges(
                adminSels
            );
        } else {
            console2.log(
                "admin batch not queued on diamond, nothing to execute",
                diamond
            );
        }

        vm.stopBroadcast();

        _assertHookInstalled(
            d,
            proposedHook
        );

        _assertGroupRouted(
            d,
            bridgeSels,
            proposedBridge
        );

        _assertGroupRouted(
            d,
            moveSels,
            proposedMove
        );

        _assertGroupRouted(
            d,
            adminSels,
            proposedAdmin
        );

        console2.log(
            "disarm block round state on diamond",
            diamond
        );

        console2.log(
            "  product / network",
            _vaultProduct(),
            _networkName()
        );

        console2.log(
            "  CohortHookFacet",
            d.transferHookFacet()
        );

        console2.log(
            "  BridgeFacet",
            d.selectorToFacet(
                bridgeSels[0]
            )
        );

        console2.log(
            "  MoveFacet",
            d.selectorToFacet(
                moveSels[0]
            )
        );

        console2.log(
            "  AdminFacet",
            d.selectorToFacet(
                adminSels[0]
            )
        );
    }

    function abort()
        external
    {
        uint256 privKey = vm.envUint(
            "PRIVATE_KEY"
        );

        (
            address diamond,
        ) = _loadVault(
            _networkName()
        );

        WiseSovrenNodesDiamond d = WiseSovrenNodesDiamond(
            payable(diamond)
        );

        vm.startBroadcast(
            privKey
        );

        if (d.transferHookChangeQueuedAt() > 0) {
            AdminFacet(diamond).cancelTransferHookFacetChange();
        }

        _cancelGroup(
            d,
            _routedBridgeSelectors(
                diamond
            )
        );

        _cancelGroup(
            d,
            _routedMoveSelectors(
                diamond
            )
        );

        _cancelGroup(
            d,
            _routedAdminSelectors(
                diamond
            )
        );

        vm.stopBroadcast();

        console2.log(
            "aborted the pending disarm block round on diamond",
            diamond
        );

        console2.log(
            "  product / network",
            _vaultProduct(),
            _networkName()
        );
    }

    function status()
        external
        view
    {
        (
            address diamond,
        ) = _loadVault(
            _networkName()
        );

        WiseSovrenNodesDiamond d = WiseSovrenNodesDiamond(
            payable(diamond)
        );

        bytes4[] memory bridgeSels = _routedBridgeSelectors(
            diamond
        );

        bytes4[] memory moveSels = _routedMoveSelectors(
            diamond
        );

        console2.log(
            "diamond",
            diamond
        );

        console2.log(
            "master",
            d.master()
        );

        console2.log(
            "transferHookFacet",
            d.transferHookFacet()
        );

        console2.log(
            "proposedTransferHookFacet",
            d.proposedTransferHookFacet()
        );

        console2.log(
            "transferHookChangeQueuedAt",
            d.transferHookChangeQueuedAt()
        );

        console2.log(
            "bridge group facet",
            d.selectorToFacet(
                bridgeSels[0]
            )
        );

        console2.log(
            "bridge proposed facet",
            d.proposedSelectorFacet(
                bridgeSels[0]
            )
        );

        console2.log(
            "bridge batch queuedAt",
            d.selectorChangeQueuedAt(
                bridgeSels[0]
            )
        );

        console2.log(
            "move group facet",
            d.selectorToFacet(
                moveSels[0]
            )
        );

        console2.log(
            "move proposed facet",
            d.proposedSelectorFacet(
                moveSels[0]
            )
        );

        console2.log(
            "move batch queuedAt",
            d.selectorChangeQueuedAt(
                moveSels[0]
            )
        );

        bytes4[] memory adminSels = _routedAdminSelectors(
            diamond
        );

        console2.log(
            "admin group facet",
            d.selectorToFacet(
                adminSels[0]
            )
        );

        console2.log(
            "admin proposed facet",
            d.proposedSelectorFacet(
                adminSels[0]
            )
        );

        console2.log(
            "admin batch queuedAt",
            d.selectorChangeQueuedAt(
                adminSels[0]
            )
        );
    }

    function _requireKeyIsMaster(
        address _diamond,
        uint256 _privKey
    )
        internal
        view
    {
        require(
            vm.addr(_privKey) == WiseSovrenNodesDiamond(payable(_diamond)).master(),
            "UpgradeCohortHookDisarmBlock: PRIVATE_KEY is not the master of this vault"
        );
    }

    /// @dev The round replaces an installed hook and two routed groups, so it may start only on a
    /// vault that has all three, and never over a pending proposal of any of them (a second
    /// propose overwrites it and restarts its clock) unless `UPGRADE_FORCE_REPROPOSE=true` is set
    /// on purpose.
    function _requireInstalledAndFree(
        address _diamond
    )
        internal
        view
    {
        WiseSovrenNodesDiamond d = WiseSovrenNodesDiamond(
            payable(_diamond)
        );

        bytes4[] memory bridgeSels = _routedBridgeSelectors(
            _diamond
        );

        bytes4[] memory moveSels = _routedMoveSelectors(
            _diamond
        );

        require(
            d.transferHookFacet() != address(0),
            "UpgradeCohortHookDisarmBlock: no transfer hook is installed on this vault"
        );

        _requireOneFacet(
            d,
            bridgeSels
        );

        _requireOneFacet(
            d,
            moveSels
        );

        bytes4[] memory adminSels = _routedAdminSelectors(
            _diamond
        );

        _requireOneFacet(
            d,
            adminSels
        );

        if (vm.envOr("UPGRADE_FORCE_REPROPOSE", false)) {
            return;
        }

        require(
            d.transferHookChangeQueuedAt() == 0,
            "UpgradeCohortHookDisarmBlock: a transfer hook proposal is already pending on this vault (a second propose would overwrite it and restart its clock; abort() first, or set UPGRADE_FORCE_REPROPOSE=true)"
        );

        require(
            d.selectorChangeQueuedAt(bridgeSels[0]) == 0,
            "UpgradeCohortHookDisarmBlock: a bridge proposal is already pending on this vault (abort() first, or set UPGRADE_FORCE_REPROPOSE=true)"
        );

        require(
            d.selectorChangeQueuedAt(moveSels[0]) == 0,
            "UpgradeCohortHookDisarmBlock: a move proposal is already pending on this vault (abort() first, or set UPGRADE_FORCE_REPROPOSE=true)"
        );

        require(
            d.selectorChangeQueuedAt(adminSels[0]) == 0,
            "UpgradeCohortHookDisarmBlock: an admin proposal is already pending on this vault (abort() first, or set UPGRADE_FORCE_REPROPOSE=true)"
        );
    }

    /// @dev The batch of a group is exactly the selectors of it the vault routes today: a
    /// selector the vault does not route (the retired referral bridge pair) stays unrouted, so
    /// the round switches nothing on.
    function _routedBridgeSelectors(
        address _diamond
    )
        internal
        view
        returns (bytes4[] memory)
    {
        return _routedOf(
            _diamond,
            WiseSovrenNodesDiamondSelectors._bridgeSelectors()
        );
    }

    function _routedMoveSelectors(
        address _diamond
    )
        internal
        view
        returns (bytes4[] memory)
    {
        return _routedOf(
            _diamond,
            WiseSovrenNodesDiamondSelectors._moveSelectors()
        );
    }

    function _routedAdminSelectors(
        address _diamond
    )
        internal
        view
        returns (bytes4[] memory)
    {
        return _routedOf(
            _diamond,
            WiseSovrenNodesDiamondSelectors._adminSelectors()
        );
    }

    function _routedOf(
        address _diamond,
        bytes4[] memory _sels
    )
        internal
        view
        returns (bytes4[] memory routed)
    {
        WiseSovrenNodesDiamond d = WiseSovrenNodesDiamond(
            payable(_diamond)
        );

        uint256 count;

        for (uint256 i; i < _sels.length; ++i) {

            if (d.selectorToFacet(_sels[i]) != address(0)) {
                count += 1;
            }
        }

        routed = new bytes4[](
            count
        );

        uint256 next;

        for (uint256 i; i < _sels.length; ++i) {

            if (d.selectorToFacet(_sels[i]) != address(0)) {

                routed[next] = _sels[i];

                next += 1;
            }
        }
    }

    function _requireOneFacet(
        WiseSovrenNodesDiamond _d,
        bytes4[] memory _sels
    )
        internal
        view
    {
        require(
            _sels.length > 0,
            "UpgradeCohortHookDisarmBlock: a group is not routed on this vault"
        );

        address facet = _d.selectorToFacet(
            _sels[0]
        );

        for (uint256 i; i < _sels.length; ++i) {
            require(
                _d.selectorToFacet(_sels[i]) == facet,
                "UpgradeCohortHookDisarmBlock: a group is routed to more than one facet on this vault"
            );
        }
    }

    function _cancelGroup(
        WiseSovrenNodesDiamond _d,
        bytes4[] memory _sels
    )
        internal
    {
        for (uint256 i; i < _sels.length; ++i) {

            if (_d.selectorChangeQueuedAt(_sels[i]) > 0) {
                _d.cancelSelectorProposal(
                    _sels[i]
                );
            }
        }
    }

    function _assertHookInstalled(
        WiseSovrenNodesDiamond _d,
        address _proposed
    )
        internal
        view
    {
        address installed = _d.transferHookFacet();

        require(
            installed != address(0)
                && installed.code.length > 0,
            "UpgradeCohortHookDisarmBlock: the vault points at no hook code after execute()"
        );

        require(
            _proposed == address(0)
                || installed == _proposed,
            "UpgradeCohortHookDisarmBlock: the vault does not point at the proposed hook after execute()"
        );

        require(
            _d.transferHookChangeQueuedAt() == 0,
            "UpgradeCohortHookDisarmBlock: a transfer hook change is still queued after execute()"
        );
    }

    function _assertGroupRouted(
        WiseSovrenNodesDiamond _d,
        bytes4[] memory _sels,
        address _proposed
    )
        internal
        view
    {
        address routed = _d.selectorToFacet(
            _sels[0]
        );

        require(
            routed != address(0)
                && routed.code.length > 0,
            "UpgradeCohortHookDisarmBlock: a group routes to no code after execute()"
        );

        require(
            _proposed == address(0)
                || routed == _proposed,
            "UpgradeCohortHookDisarmBlock: a group does not route to its proposed facet after execute()"
        );

        for (uint256 i; i < _sels.length; ++i) {
            require(
                _d.selectorToFacet(_sels[i]) == routed,
                "UpgradeCohortHookDisarmBlock: a selector routes to another facet after execute() (its proposal was missing or cancelled)"
            );

            require(
                _d.selectorChangeQueuedAt(_sels[i]) == 0,
                "UpgradeCohortHookDisarmBlock: a selector is still queued after execute()"
            );
        }
    }
}

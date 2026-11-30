// SPDX-License-Identifier: UNLICENSED

pragma solidity =0.8.36;

import {Test} from "forge-std/Test.sol";

import {WiseSovrenNodesDiamondErrors} from "../../../src/diamond/vault/WiseSovrenNodesDiamondErrors.sol";
import {SelectorTimelockNotElapsed} from "../../../src/diamond/shared/DiamondErrors.sol";
import {BridgeFacet} from "../../../src/diamond/vault/facets/BridgeFacet.sol";
import {MoveFacet} from "../../../src/diamond/vault/facets/MoveFacet.sol";

import {WiseSovrenNodesDiamondSelectors} from "../../../script/diamond/WiseSovrenNodesDiamondSelectors.sol";

import {UpgradeCohortHookDisarmBlock} from "../../../script/diamond/UpgradeCohortHookDisarmBlock.s.sol";

/**
 * @dev Minimal local surface of the LIVE WiseSovrenNodes diamond used by
 * the transfer hook rehearsal, driven through the diamond's own dispatcher.
 */
interface ISovrenHookVault {

    function master()
        external
        view
        returns (address);

    function proposeOwner(
        address proposedOwner
    )
        external;

    function claimOwnership()
        external;

    function USD_TOKEN()
        external
        view
        returns (address);

    function transferHookFacet()
        external
        view
        returns (address);

    function proposedTransferHookFacet()
        external
        view
        returns (address);

    function transferHookChangeQueuedAt()
        external
        view
        returns (uint256);

    function executeTransferHookFacetChange()
        external;

    function selectorToFacet(
        bytes4 selector
    )
        external
        view
        returns (address);

    function selectorChangeQueuedAt(
        bytes4 selector
    )
        external
        view
        returns (uint256);

    function executeSelectorChanges(
        bytes4[] memory selectors
    )
        external;

    function paused()
        external
        view
        returns (bool);

    function unpauseDeposits()
        external;

    function depositsDisabled()
        external
        view
        returns (bool);

    function setDepositsDisabled(
        bool disabled
    )
        external;

    function setGraceFreezeEnabled(
        bool enabled
    )
        external;

    function setTotalDepositCap(
        uint256 cap
    )
        external;

    function setCohortSyncEnabled(
        bool enabled
    )
        external;

    function getCohortSyncEnabled()
        external
        view
        returns (bool);

    function totalSupply()
        external
        view
        returns (uint256);

    function balanceOf(
        address account
    )
        external
        view
        returns (uint256);

    function approve(
        address spender,
        uint256 amount
    )
        external
        returns (bool);

    function transfer(
        address to,
        uint256 amount
    )
        external
        returns (bool);

    function transferFrom(
        address from,
        address to,
        uint256 amount
    )
        external
        returns (bool);

    function depositWithReferral(
        uint256 amount,
        address referrer
    )
        external;

    function syncReferee(
        address user
    )
        external;

    function getTrackedContribution(
        address user
    )
        external
        view
        returns (uint256);

    function getCohortScore(
        address referrer
    )
        external
        view
        returns (uint256);
}

interface IUsdUnits {

    function decimals()
        external
        view
        returns (uint8);
}

/**
 * @dev Rehearses the transfer hook upgrade on a fork of the live vault by
 * driving the broadcast script itself: on the fork the live master hands
 * the master role to the test key (`proposeOwner` and `claimOwnership`),
 * the key goes into PRIVATE_KEY, and `UpgradeCohortHookDisarmBlock.propose()`
 * deploys the new {CohortHookFacet} and proposes it as the transfer hook, a
 * premature execute reverts on the real 3-day timelock, `execute()`
 * installs it after the delay and post asserts the pointer, and `abort()`
 * cancels a pending proposal while the live hook stays. Around the swap the
 * scenario pins the rule the build changes against the live state: before
 * it a referee's transfer inside a disarm goes through and leaves the stake
 * in the referrer's book; after it the armed vault moves shares and clamps
 * as before, a transfer and a spender's transferFrom inside a disarm revert
 * `CohortSyncDisabled`, and after the re-arm shares move again. A paused
 * vault is unpaused on the fork for the staging deposit. Run one lane per
 * invocation: the script reads VAULT_PRODUCT and PRIVATE_KEY from the
 * process environment.
 */
abstract contract CohortHookDisarmBlockForkBase is Test {

    struct Cfg {
        string rpc;
        string product;
        string network;
    }

    uint256 internal constant DEPOSIT_UNITS = 100_000;

    uint256 internal constant HOOK_DELAY = 3 days;

    ISovrenHookVault internal v;

    address internal diamond;

    address internal usd;

    address internal liveMaster;

    uint256 internal amount;

    address internal operator;

    uint256 internal operatorPk;

    address internal user;

    address internal referrer;

    address internal sink;

    address internal stranger;

    UpgradeCohortHookDisarmBlock internal script;

    function _config()
        internal
        pure
        virtual
        returns (Cfg memory);

    function setUp()
        public
    {
        Cfg memory cfg = _config();

        string memory json = vm.readFile(
            string.concat(
                "config/vault.",
                cfg.product,
                ".",
                cfg.network,
                ".json"
            )
        );

        diamond = vm.parseJsonAddress(
            json,
            ".diamond"
        );

        vm.createSelectFork(
            cfg.rpc
        );

        require(
            diamond.code.length > 0,
            "diamond not deployed on this fork"
        );

        v = ISovrenHookVault(
            diamond
        );

        usd = v.USD_TOKEN();

        liveMaster = v.master();

        amount = DEPOSIT_UNITS
            * 10 ** IUsdUnits(usd).decimals();

        (
            operator,
            operatorPk
        ) = makeAddrAndKey(
            "hookBlockOperator"
        );

        user = makeAddr(
            "hookBlockUser"
        );

        referrer = makeAddr(
            "hookBlockReferrer"
        );

        sink = makeAddr(
            "hookBlockSink"
        );

        stranger = makeAddr(
            "hookBlockStranger"
        );

        script = new UpgradeCohortHookDisarmBlock();

        vm.setEnv(
            "VAULT_PRODUCT",
            cfg.product
        );
    }

    function test_hookBlock_scriptUpgradeThenDisarmSpanBlocksShareMoves()
        public
    {
        address liveHook = v.transferHookFacet();

        assertTrue(
            liveHook != address(0),
            "a cohort hook must be installed on the live vault"
        );

        assertTrue(
            v.getCohortSyncEnabled(),
            "the live vault must be armed"
        );

        _handOverMaster();

        _referredDeposit();

        assertEq(
            v.getTrackedContribution(
                user
            ),
            amount,
            "the staging deposit must be tracked"
        );

        uint256 snapshot = vm.snapshotState();

        _setArmed(
            false
        );

        assertTrue(
            _moveOutRevert() != WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector,
            "live move facet: a move out inside the disarm must not hit the block yet"
        );

        assertTrue(
            _bridgeOutRevert() != WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector,
            "live bridge facet: a bridge out inside the disarm must not hit the block yet"
        );

        vm.prank(
            user
        );

        v.transfer(
            sink,
            amount
        );

        _setArmed(
            true
        );

        assertEq(
            v.balanceOf(
                user
            ),
            0,
            "live hook: the transfer inside the disarm must go through"
        );

        assertEq(
            v.getTrackedContribution(
                user
            ),
            amount,
            "live hook: the stake must stay tracked after the re-arm"
        );

        vm.revertToState(
            snapshot
        );

        uint256 unroutedBefore = _unroutedCount(
            WiseSovrenNodesDiamondSelectors._bridgeSelectors()
        )
            + _unroutedCount(
                WiseSovrenNodesDiamondSelectors._moveSelectors()
            )
            + _unroutedCount(
                WiseSovrenNodesDiamondSelectors._adminSelectors()
            );

        _upgradeThroughScript(
            liveHook
        );

        assertEq(
            _unroutedCount(
                WiseSovrenNodesDiamondSelectors._bridgeSelectors()
            )
                + _unroutedCount(
                    WiseSovrenNodesDiamondSelectors._moveSelectors()
                )
                + _unroutedCount(
                    WiseSovrenNodesDiamondSelectors._adminSelectors()
                ),
            unroutedBefore,
            "the round must not route a selector the live vault does not route"
        );

        assertEq(
            v.selectorToFacet(
                BridgeFacet.bridgeToVaultWithReferral.selector
            ),
            address(0),
            "the retired referral bridge selector must stay unrouted"
        );

        vm.prank(
            user
        );

        v.transfer(
            sink,
            amount / 4
        );

        _sync();

        assertEq(
            v.getTrackedContribution(
                user
            ),
            amount - amount / 4,
            "new hook: an armed transfer must clamp as before"
        );

        _setArmed(
            false
        );

        vm.expectRevert(
            WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector
        );

        vm.prank(
            user
        );

        v.transfer(
            sink,
            amount / 4
        );

        vm.prank(
            user
        );

        v.approve(
            stranger,
            amount / 4
        );

        vm.expectRevert(
            WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector
        );

        vm.prank(
            stranger
        );

        v.transferFrom(
            user,
            stranger,
            amount / 4
        );

        assertEq(
            _moveOutRevert(),
            WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector,
            "new move facet: a move out inside the disarm must revert on the block"
        );

        assertEq(
            _bridgeOutRevert(),
            WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector,
            "new bridge facet: a bridge out inside the disarm must revert on the block"
        );

        assertEq(
            v.balanceOf(
                user
            ),
            amount - amount / 4,
            "new build: no share may leave the holder inside the disarm"
        );

        vm.warp(
            block.timestamp + 1 hours
        );

        _setArmed(
            true
        );

        vm.prank(
            user
        );

        v.transfer(
            sink,
            amount / 4
        );

        assertTrue(
            _moveOutRevert() != WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector,
            "after the re-arm a move out must pass the block"
        );

        assertTrue(
            _bridgeOutRevert() != WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector,
            "after the re-arm a bridge out must pass the block"
        );

        _sync();

        assertEq(
            v.getTrackedContribution(
                user
            ),
            amount / 2,
            "new hook: after the re-arm a transfer must move and clamp"
        );

        assertEq(
            v.getTrackedContribution(
                user
            ),
            v.balanceOf(
                user
            ),
            "the tracked stake must equal the balance held"
        );
    }

    function test_hookBlock_abortCancelsTheProposalAndKeepsTheLiveHook()
        public
    {
        address liveHook = v.transferHookFacet();

        address liveBridge = v.selectorToFacet(
            BridgeFacet.bridgeToVault.selector
        );

        address liveMove = v.selectorToFacet(
            MoveFacet.moveBetweenVaults.selector
        );

        _handOverMaster();

        script.propose();

        assertTrue(
            v.transferHookChangeQueuedAt() > 0,
            "propose must queue the hook change"
        );

        bytes4[] memory bridgeSels = _routedOf(
            WiseSovrenNodesDiamondSelectors._bridgeSelectors()
        );

        bytes4[] memory moveSels = _routedOf(
            WiseSovrenNodesDiamondSelectors._moveSelectors()
        );

        assertTrue(
            v.selectorChangeQueuedAt(bridgeSels[0]) > 0
                && v.selectorChangeQueuedAt(moveSels[0]) > 0,
            "propose must queue the bridge and the move batch"
        );

        script.abort();

        _assertGroup(
            bridgeSels,
            liveBridge
        );

        _assertGroup(
            moveSels,
            liveMove
        );

        assertEq(
            v.transferHookChangeQueuedAt(),
            0,
            "abort must clear the queue"
        );

        assertEq(
            v.proposedTransferHookFacet(),
            address(0),
            "abort must clear the proposed hook"
        );

        assertEq(
            v.transferHookFacet(),
            liveHook,
            "abort must leave the live hook installed"
        );
    }

    // ---- the script driven upgrade ----

    function _handOverMaster()
        internal
    {
        vm.prank(
            liveMaster
        );

        v.proposeOwner(
            operator
        );

        vm.prank(
            operator
        );

        v.claimOwnership();

        assertEq(
            v.master(),
            operator,
            "the fork handover must make the test key the master"
        );

        vm.setEnv(
            "PRIVATE_KEY",
            vm.toString(
                operatorPk
            )
        );
    }

    function _upgradeThroughScript(
        address _liveHook
    )
        internal
    {
        script.status();

        script.propose();

        uint256 proposedAt = block.timestamp;

        address proposed = v.proposedTransferHookFacet();

        assertTrue(
            v.transferHookChangeQueuedAt() > 0,
            "propose must queue the hook change"
        );

        assertTrue(
            proposed != _liveHook
                && proposed.code.length > 0,
            "propose must deploy a new hook"
        );

        vm.expectRevert(
            WiseSovrenNodesDiamondErrors.TransferHookTimelockNotElapsed.selector
        );

        vm.prank(
            operator
        );

        v.executeTransferHookFacetChange();

        assertEq(
            v.transferHookFacet(),
            _liveHook,
            "the live hook must stay until the delay has passed"
        );

        bytes4[] memory bridgeSels = _routedOf(
            WiseSovrenNodesDiamondSelectors._bridgeSelectors()
        );

        bytes4[] memory moveSels = _routedOf(
            WiseSovrenNodesDiamondSelectors._moveSelectors()
        );

        address liveBridge = v.selectorToFacet(
            bridgeSels[0]
        );

        address liveMove = v.selectorToFacet(
            moveSels[0]
        );

        address liveAdmin = v.selectorToFacet(
            ISovrenHookVault.setCohortSyncEnabled.selector
        );

        vm.expectRevert(
            SelectorTimelockNotElapsed.selector
        );

        vm.prank(
            operator
        );

        v.executeSelectorChanges(
            bridgeSels
        );

        vm.warp(
            proposedAt + HOOK_DELAY + 1
        );

        script.execute();

        assertEq(
            v.transferHookFacet(),
            proposed,
            "execute must install the proposed hook"
        );

        assertEq(
            v.transferHookChangeQueuedAt(),
            0,
            "nothing may stay queued after execute"
        );

        address newBridge = v.selectorToFacet(
            bridgeSels[0]
        );

        address newMove = v.selectorToFacet(
            moveSels[0]
        );

        assertTrue(
            newBridge != liveBridge
                && newBridge.code.length > 0
                && newMove != liveMove
                && newMove.code.length > 0,
            "execute must route both groups to new facets"
        );

        _assertGroup(
            bridgeSels,
            newBridge
        );

        _assertGroup(
            moveSels,
            newMove
        );

        bytes4[] memory adminSels = _routedOf(
            WiseSovrenNodesDiamondSelectors._adminSelectors()
        );

        address newAdmin = v.selectorToFacet(
            adminSels[0]
        );

        assertTrue(
            newAdmin != liveAdmin
                && newAdmin.code.length > 0,
            "execute must route the admin group to a new facet"
        );

        _assertGroup(
            adminSels,
            newAdmin
        );

        script.execute();

        assertEq(
            v.transferHookFacet(),
            proposed,
            "a second execute must change nothing"
        );

        _assertGroup(
            bridgeSels,
            newBridge
        );

        _assertGroup(
            moveSels,
            newMove
        );

        script.status();
    }

    // ---- the scenario helpers ----

    function _routedOf(
        bytes4[] memory _sels
    )
        internal
        view
        returns (bytes4[] memory routed)
    {
        uint256 count;

        for (uint256 i; i < _sels.length; ++i) {

            if (v.selectorToFacet(_sels[i]) != address(0)) {
                count += 1;
            }
        }

        routed = new bytes4[](
            count
        );

        uint256 next;

        for (uint256 i; i < _sels.length; ++i) {

            if (v.selectorToFacet(_sels[i]) != address(0)) {

                routed[next] = _sels[i];

                next += 1;
            }
        }
    }

    function _unroutedCount(
        bytes4[] memory _sels
    )
        internal
        view
        returns (uint256 count)
    {
        for (uint256 i; i < _sels.length; ++i) {

            if (v.selectorToFacet(_sels[i]) == address(0)) {
                count += 1;
            }
        }
    }

    function _assertGroup(
        bytes4[] memory _sels,
        address _facet
    )
        internal
        view
    {
        for (uint256 i; i < _sels.length; ++i) {

            assertEq(
                v.selectorToFacet(
                    _sels[i]
                ),
                _facet,
                "every selector of the group must route to the one facet"
            );

            assertEq(
                v.selectorChangeQueuedAt(
                    _sels[i]
                ),
                0,
                "nothing of the group may stay queued"
            );
        }
    }

    function _revertSelector(
        bytes memory _callData
    )
        internal
        returns (bytes4 selector)
    {
        vm.prank(
            user
        );

        (
            bool ok,
            bytes memory returnData
        ) = diamond.call(
            _callData
        );

        assertFalse(
            ok,
            "the probe call must revert"
        );

        if (returnData.length >= 4) {
            selector = bytes4(
                returnData
            );
        }
    }

    function _moveOutRevert()
        internal
        returns (bytes4)
    {
        return _revertSelector(
            abi.encodeCall(
                MoveFacet.moveBetweenVaults,
                (
                    stranger,
                    1
                )
            )
        );
    }

    function _bridgeOutRevert()
        internal
        returns (bytes4)
    {
        return _revertSelector(
            abi.encodeCall(
                BridgeFacet.bridgeToVault,
                (
                    type(uint64).max,
                    1
                )
            )
        );
    }

    function _setArmed(
        bool _armed
    )
        internal
    {
        vm.prank(
            operator
        );

        v.setCohortSyncEnabled(
            _armed
        );
    }

    function _sync()
        internal
    {
        vm.prank(
            stranger
        );

        v.syncReferee(
            user
        );
    }

    function _referredDeposit()
        internal
    {
        if (v.paused()) {

            vm.prank(
                operator
            );

            v.unpauseDeposits();
        }

        if (v.depositsDisabled()) {

            vm.prank(
                operator
            );

            v.setDepositsDisabled(
                false
            );
        }

        vm.prank(
            operator
        );

        v.setGraceFreezeEnabled(
            false
        );

        uint256 liftedCap = v.totalSupply()
            + 100 * amount;

        vm.prank(
            operator
        );

        v.setTotalDepositCap(
            liftedCap
        );

        deal(
            usd,
            user,
            amount
        );

        vm.prank(
            user
        );

        (
            bool ok,
        ) = usd.call(
            abi.encodeWithSignature(
                "approve(address,uint256)",
                diamond,
                type(uint256).max
            )
        );

        require(
            ok,
            "usd approve failed"
        );

        vm.prank(
            user
        );

        v.depositWithReferral(
            amount,
            referrer
        );
    }
}

contract CohortHookDisarmBlockUsdcMainnetFork is CohortHookDisarmBlockForkBase {

    function _config()
        internal
        pure
        override
        returns (Cfg memory)
    {
        return Cfg({
            rpc: "mainnet",
            product: "usdc",
            network: "mainnet"
        });
    }
}

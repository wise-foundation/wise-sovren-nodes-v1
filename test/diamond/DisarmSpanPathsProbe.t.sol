// SPDX-License-Identifier: UNLICENSED

pragma solidity =0.8.36;

import {Client} from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";

import {AdminFacet} from "../../src/diamond/vault/facets/AdminFacet.sol";
import {UserFacet} from "../../src/diamond/vault/facets/UserFacet.sol";
import {MoveFacet} from "../../src/diamond/vault/facets/MoveFacet.sol";
import {BridgeFacet} from "../../src/diamond/vault/facets/BridgeFacet.sol";
import {QueueJoinLeaveFacet} from "../../src/diamond/vault/facets/QueueJoinLeaveFacet.sol";
import {QueueFulfillFacet} from "../../src/diamond/vault/facets/QueueFulfillFacet.sol";
import {ReferralFacet} from "../../src/diamond/vault/facets/pending/ReferralFacet.sol";
import {WiseSovrenNodesDiamondErrors} from "../../src/diamond/vault/WiseSovrenNodesDiamondErrors.sol";

import {WiseSovrenNodesCohortMoveBridgeQueueTest} from "./WiseSovrenNodesCohortMoveBridgeQueue.t.sol";
import {CohortUplineCarryTest} from "./CohortStakeLeaveAndUplineCarry.t.sol";

/**
 * @dev Probe of the span a vault spends paused and disarmed: every path a
 * user can still reach is run inside the span and, where a control makes
 * sense, again on the armed vault from the same snapshot, and the books
 * are compared. Run with `--match-test test_span`.
 */
contract DisarmSpanPathsProbeTest is WiseSovrenNodesCohortMoveBridgeQueueTest {

    bytes internal constant ENFORCED_PAUSE = "Pausable: paused";

    struct Books {
        uint256 balanceUser;
        uint256 trackedUser;
        uint256 attributedUser;
        uint256 trackedBuyer;
        uint256 trackedOutsider;
        uint256 scoreReferrer;
    }

    function _enterSpan()
        internal
    {
        AdminFacet(address(diamond)).pauseDeposits();

        AdminFacet(address(diamond)).setCohortSyncEnabled(
            false
        );
    }

    function _exitSpan()
        internal
    {
        AdminFacet(address(diamond)).setCohortSyncEnabled(
            true
        );

        AdminFacet(address(diamond)).unpauseDeposits();
    }

    function _syncAll()
        internal
    {
        vm.startPrank(
            poker
        );

        _recorder().syncReferee(
            user1
        );

        _recorder().syncReferee(
            buyer
        );

        _recorder().syncReferee(
            outsider
        );

        vm.stopPrank();
    }

    function _books()
        internal
        view
        returns (Books memory books)
    {
        books.balanceUser = diamond.balanceOf(
            user1
        );

        books.trackedUser = _recorder().getTrackedContribution(
            user1
        );

        books.attributedUser = _recorder().getAttributedContribution(
            user1
        );

        books.trackedBuyer = _recorder().getTrackedContribution(
            buyer
        );

        books.trackedOutsider = _recorder().getTrackedContribution(
            outsider
        );

        books.scoreReferrer = _recorder().getCohortScore(
            refA
        );
    }

    function _logBooks(
        string memory _label,
        Books memory _b
    )
        internal
    {
        emit log_string(
            _label
        );

        emit log_named_uint(
            "  balance(user1)",
            _b.balanceUser
        );

        emit log_named_uint(
            "  tracked(user1)",
            _b.trackedUser
        );

        emit log_named_uint(
            "  attributed(user1)",
            _b.attributedUser
        );

        emit log_named_uint(
            "  tracked(buyer)",
            _b.trackedBuyer
        );

        emit log_named_uint(
            "  tracked(outsider)",
            _b.trackedOutsider
        );

        emit log_named_uint(
            "  score(refA)",
            _b.scoreReferrer
        );
    }

    function _assertSameBooks(
        Books memory _span,
        Books memory _armed
    )
        internal
        pure
    {
        assertEq(
            _span.balanceUser,
            _armed.balanceUser
        );

        assertEq(
            _span.trackedUser,
            _armed.trackedUser
        );

        assertEq(
            _span.attributedUser,
            _armed.attributedUser
        );

        assertEq(
            _span.trackedBuyer,
            _armed.trackedBuyer
        );

        assertEq(
            _span.trackedOutsider,
            _armed.trackedOutsider
        );

        assertEq(
            _span.scoreReferrer,
            _armed.scoreReferrer
        );
    }

    function _stage()
        internal
        returns (
            uint256 firstId,
            uint256 secondId
        )
    {
        _arm();

        _depositWithReferralAs(
            user1,
            DEPOSIT,
            refA
        );

        vm.prank(
            user1
        );

        (
            ,
            firstId
        ) = QueueJoinLeaveFacet(address(diamond)).joinQue(
            1_000 * 1e6,
            0
        );

        vm.prank(
            user1
        );

        (
            ,
            secondId
        ) = QueueJoinLeaveFacet(address(diamond)).joinQue(
            1_000 * 1e6,
            0
        );

        _fundAndApprove(
            buyer,
            10_000 * 1e6
        );

        vm.warp(
            block.timestamp + 1 days
        );
    }

    function _runBoth(
        function(uint256, uint256) internal _actions
    )
        internal
        returns (
            Books memory span,
            Books memory armed
        )
    {
        (
            uint256 firstId,
            uint256 secondId
        ) = _stage();

        uint256 snapshot = vm.snapshotState();

        _enterSpan();

        _actions(
            firstId,
            secondId
        );

        vm.warp(
            block.timestamp + 1 hours
        );

        _exitSpan();

        _syncAll();

        span = _books();

        vm.revertToState(
            snapshot
        );

        _actions(
            firstId,
            secondId
        );

        vm.warp(
            block.timestamp + 1 hours
        );

        _syncAll();

        armed = _books();

        _logBooks(
            "inside the paused, disarmed span, after re-arm and sync",
            span
        );

        _logBooks(
            "same actions on the armed vault, after sync",
            armed
        );
    }

    function _queueExits(
        uint256 _firstId,
        uint256 _secondId
    )
        internal
    {
        vm.prank(
            user1
        );

        QueueJoinLeaveFacet(address(diamond)).leaveQue(
            _firstId,
            0
        );

        vm.prank(
            user1
        );

        QueueJoinLeaveFacet(address(diamond)).reduceQueAmount(
            _secondId,
            0,
            400 * 1e6
        );
    }

    function _queueFills(
        uint256 _firstId,
        uint256 _secondId
    )
        internal
    {
        vm.prank(
            buyer
        );

        QueueFulfillFacet(address(diamond)).fulfillOrder(
            _firstId,
            0
        );

        vm.prank(
            buyer
        );

        QueueFulfillFacet(address(diamond)).partiallyFulfillOrder(
            _secondId,
            0,
            300 * 1e6
        );
    }

    function _plainArrival(
        uint256,
        uint256
    )
        internal
    {
        Client.Any2EVMMessage memory message = Client.Any2EVMMessage({
            messageId: bytes32(uint256(0x5A1)),
            sourceChainSelector: DEST_SELECTOR,
            sender: abi.encode(CROSS_CHAIN_PEER),
            data: abi.encode(user1, uint256(2_000 * 1e6)),
            destTokenAmounts: new Client.EVMTokenAmount[](0)
        });

        vm.prank(
            address(router)
        );

        BridgeFacet(address(diamond)).ccipReceive(
            message
        );
    }

    function test_span_gatedPaths_allRevertWhilePaused()
        public
    {
        (
            uint256 firstId,
        ) = _stage();

        _fundAndApprove(
            user1,
            10_000 * 1e6
        );

        vm.deal(
            user1,
            1 ether
        );

        _enterSpan();

        vm.startPrank(
            user1
        );

        vm.expectRevert(
            ENFORCED_PAUSE
        );

        UserFacet(address(diamond)).deposit(
            1_000 * 1e6
        );

        vm.expectRevert(
            ENFORCED_PAUSE
        );

        ReferralFacet(address(diamond)).depositWithReferral(
            1_000 * 1e6,
            refA
        );

        vm.expectRevert(
            ENFORCED_PAUSE
        );

        UserFacet(address(diamond)).compoundInterest();

        vm.expectRevert(
            ENFORCED_PAUSE
        );

        QueueJoinLeaveFacet(address(diamond)).joinQue(
            1_000 * 1e6,
            0
        );

        vm.expectRevert(
            ENFORCED_PAUSE
        );

        QueueJoinLeaveFacet(address(diamond)).switchQueIncentive(
            firstId,
            0,
            0
        );

        vm.expectRevert(
            ENFORCED_PAUSE
        );

        BridgeFacet(address(diamond)).bridgeToVault{value: 0.01 ether}(
            DEST_SELECTOR,
            1_000 * 1e6
        );

        vm.expectRevert(
            ENFORCED_PAUSE
        );

        MoveFacet(address(diamond)).moveBetweenVaults(
            address(peer),
            1_000 * 1e6
        );

        vm.stopPrank();

        vm.expectRevert(
            ENFORCED_PAUSE
        );

        vm.prank(
            address(peer)
        );

        MoveFacet(address(diamond)).mintFromPeer(
            user1,
            1_000 * 1e6
        );
    }

    function test_span_queueLeaveAndReduce_sameBooksAsArmed()
        public
    {
        (
            Books memory span,
            Books memory armed
        ) = _runBoth(
            _queueExits
        );

        _assertSameBooks(
            span,
            armed
        );

        assertLe(
            span.trackedUser,
            span.balanceUser
        );
    }

    function test_span_queueFills_sameBooksAsArmed()
        public
    {
        (
            Books memory span,
            Books memory armed
        ) = _runBoth(
            _queueFills
        );

        _assertSameBooks(
            span,
            armed
        );

        assertEq(
            span.trackedBuyer,
            0
        );
    }

    function test_span_plainBridgeArrival_sameBooksAsArmed()
        public
    {
        (
            Books memory span,
            Books memory armed
        ) = _runBoth(
            _plainArrival
        );

        _assertSameBooks(
            span,
            armed
        );
    }

    function test_span_transferAway_revertsInsideTheSpan()
        public
    {
        _stage();

        vm.prank(
            user1
        );

        diamond.approve(
            outsider,
            1_000 * 1e6
        );

        _enterSpan();

        vm.expectRevert(
            WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector
        );

        vm.prank(
            user1
        );

        diamond.transfer(
            outsider,
            3_000 * 1e6
        );

        vm.expectRevert(
            WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector
        );

        vm.prank(
            outsider
        );

        diamond.transferFrom(
            user1,
            outsider,
            1_000 * 1e6
        );

        vm.warp(
            block.timestamp + 1 hours
        );

        _exitSpan();

        vm.warp(
            block.timestamp + 2 weeks
        );

        _syncAll();

        Books memory books = _books();

        assertEq(
            books.balanceUser,
            3_000 * 1e6
        );

        assertEq(
            books.trackedUser,
            3_000 * 1e6
        );

        assertEq(
            books.scoreReferrer,
            3_000 * 1e6
        );
    }

    // ---- a disarm that is NOT paused ----

    function _runOpenDisarm(
        function(uint256, uint256) internal _actions
    )
        internal
        returns (
            Books memory spanBeforeSync,
            Books memory spanAfterSync,
            Books memory armed
        )
    {
        _stage();

        _fundAndApprove(
            user1,
            10_000 * 1e6
        );

        vm.deal(
            user1,
            1 ether
        );

        uint256 snapshot = vm.snapshotState();

        AdminFacet(address(diamond)).setCohortSyncEnabled(
            false
        );

        _actions(
            0,
            0
        );

        vm.warp(
            block.timestamp + 1 hours
        );

        AdminFacet(address(diamond)).setCohortSyncEnabled(
            true
        );

        spanBeforeSync = _books();

        _syncAll();

        spanAfterSync = _books();

        vm.revertToState(
            snapshot
        );

        _actions(
            0,
            0
        );

        vm.warp(
            block.timestamp + 1 hours
        );

        _syncAll();

        armed = _books();

        _logBooks(
            "open disarm, after the re-arm, before any sync",
            spanBeforeSync
        );

        _logBooks(
            "open disarm, after sync",
            spanAfterSync
        );

        _logBooks(
            "armed vault",
            armed
        );
    }

    function _bridgeOut(
        uint256,
        uint256
    )
        internal
    {
        uint256 fee = 0.01 ether;

        vm.prank(
            user1
        );

        BridgeFacet(address(diamond)).bridgeToVault{value: fee}(
            DEST_SELECTOR,
            1_000 * 1e6
        );
    }

    function _moveOut(
        uint256,
        uint256
    )
        internal
    {
        vm.prank(
            user1
        );

        MoveFacet(address(diamond)).moveBetweenVaults(
            address(peer),
            1_000 * 1e6
        );
    }

    function _depositMore(
        uint256,
        uint256
    )
        internal
    {
        vm.prank(
            user1
        );

        UserFacet(address(diamond)).deposit(
            1_000 * 1e6
        );
    }

    function test_span_openDisarm_joinQue_reverts()
        public
    {
        _stage();

        AdminFacet(address(diamond)).setCohortSyncEnabled(
            false
        );

        vm.expectRevert(
            WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector
        );

        vm.prank(
            user1
        );

        QueueJoinLeaveFacet(address(diamond)).joinQue(
            1_000 * 1e6,
            0
        );
    }

    function test_span_openDisarm_bridgeOut_reverts()
        public
    {
        _stage();

        vm.deal(
            user1,
            1 ether
        );

        AdminFacet(address(diamond)).setCohortSyncEnabled(
            false
        );

        vm.expectRevert(
            WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector
        );

        _bridgeOut(
            0,
            0
        );
    }

    function test_span_openDisarm_moveOut_reverts()
        public
    {
        _stage();

        vm.deal(
            user1,
            1 ether
        );

        AdminFacet(address(diamond)).setCohortSyncEnabled(
            false
        );

        vm.expectRevert(
            WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector
        );

        _moveOut(
            0,
            0
        );
    }

    function test_span_openDisarm_deposit_neverCredited()
        public
    {
        (
            ,
            Books memory afterSync,
            Books memory armed
        ) = _runOpenDisarm(
            _depositMore
        );

        assertEq(
            afterSync.balanceUser,
            4_000 * 1e6
        );

        assertEq(
            afterSync.trackedUser,
            3_000 * 1e6
        );

        assertEq(
            afterSync.scoreReferrer,
            3_000 * 1e6
        );

        assertEq(
            armed.trackedUser,
            4_000 * 1e6
        );

        assertEq(
            armed.scoreReferrer,
            4_000 * 1e6
        );
    }

    function _bridgeOutWithReferral(
        uint256,
        uint256
    )
        internal
    {
        uint256 fee = 0.01 ether;

        vm.prank(
            user1
        );

        BridgeFacet(address(diamond)).bridgeToVaultWithReferral{value: fee}(
            DEST_SELECTOR,
            1_000 * 1e6,
            abi.encode(
                refA
            )
        );
    }

    function _depositReferred(
        uint256,
        uint256
    )
        internal
    {
        vm.prank(
            user1
        );

        ReferralFacet(address(diamond)).depositWithReferral(
            1_000 * 1e6,
            refA
        );
    }

    function _compound(
        uint256,
        uint256
    )
        internal
    {
        vm.warp(
            block.timestamp + 30 days
        );

        vm.prank(
            user1
        );

        UserFacet(address(diamond)).compoundInterest();
    }

    function test_span_openDisarm_transferFrom_reverts()
        public
    {
        _stage();

        vm.prank(
            user1
        );

        diamond.approve(
            outsider,
            1_000 * 1e6
        );

        AdminFacet(address(diamond)).setCohortSyncEnabled(
            false
        );

        vm.expectRevert(
            WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector
        );

        vm.prank(
            outsider
        );

        diamond.transferFrom(
            user1,
            outsider,
            1_000 * 1e6
        );
    }

    function test_span_openDisarm_bridgeOutWithReferral_reverts()
        public
    {
        _stage();

        vm.deal(
            user1,
            1 ether
        );

        AdminFacet(address(diamond)).setCohortSyncEnabled(
            false
        );

        vm.expectRevert(
            WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector
        );

        _bridgeOutWithReferral(
            0,
            0
        );
    }

    function test_span_openDisarm_depositWithReferral_neverCredited()
        public
    {
        (
            ,
            Books memory afterSync,
            Books memory armed
        ) = _runOpenDisarm(
            _depositReferred
        );

        assertEq(
            afterSync.balanceUser,
            4_000 * 1e6
        );

        assertEq(
            afterSync.trackedUser,
            3_000 * 1e6
        );

        assertEq(
            armed.trackedUser,
            4_000 * 1e6
        );
    }

    function test_span_openDisarm_compound_neverCredited()
        public
    {
        (
            ,
            Books memory afterSync,
            Books memory armed
        ) = _runOpenDisarm(
            _compound
        );

        assertGt(
            afterSync.balanceUser,
            3_000 * 1e6
        );

        assertEq(
            afterSync.balanceUser,
            armed.balanceUser
        );

        assertEq(
            afterSync.trackedUser,
            3_000 * 1e6
        );

        assertEq(
            armed.trackedUser,
            armed.balanceUser
        );
    }

    // ---- every other function still open in the paused span ----

    function test_span_everyOtherOpenFunction_movesNoShareAndNoBook()
        public
    {
        _stage();

        _enterSpan();

        Books memory beforeCalls = _books();

        uint256 supplyBefore = diamond.totalSupply();

        uint256 buyerBefore = diamond.balanceOf(
            buyer
        );

        uint256 outsiderBefore = diamond.balanceOf(
            outsider
        );

        bytes[] memory calls = new bytes[](14);

        calls[0] = abi.encodeWithSignature(
            "approve(address,uint256)",
            outsider,
            1_000 * 1e6
        );

        calls[1] = abi.encodeWithSignature(
            "increaseAllowance(address,uint256)",
            outsider,
            1_000 * 1e6
        );

        calls[2] = abi.encodeWithSignature(
            "decreaseAllowance(address,uint256)",
            outsider,
            500 * 1e6
        );

        calls[3] = abi.encodeWithSignature(
            "setAutoCompoundAllowed(bool)",
            true
        );

        calls[4] = abi.encodeWithSignature(
            "setProxyBenefactor(address)",
            outsider
        );

        calls[5] = abi.encodeWithSignature(
            "sweepOverhang()"
        );

        calls[6] = abi.encodeWithSignature(
            "burnWise()"
        );

        calls[7] = abi.encodeWithSignature(
            "triggerAssignInterest(address)",
            user1
        );

        calls[8] = abi.encodeWithSignature(
            "increaseProxyBalance(address,uint256)",
            user1,
            1_000 * 1e6
        );

        calls[9] = abi.encodeWithSignature(
            "decreaseProxyBalance(address,uint256)",
            user1,
            1_000 * 1e6
        );

        calls[10] = abi.encodeWithSignature(
            "applyDepositAccumHook(address,uint256)",
            user1,
            1_000 * 1e6
        );

        calls[11] = abi.encodeWithSignature(
            "syncReferee(address)",
            user1
        );

        calls[12] = abi.encodeWithSignature(
            "advanceBook(address,uint256)",
            refA,
            104
        );

        calls[13] = abi.encodeWithSignature(
            "receiveReferrerFlip(address,address,address)",
            user1,
            refA,
            refB
        );

        uint256 succeeded;

        for (uint256 i; i < calls.length; ++i) {

            vm.prank(
                user1
            );

            (
                bool ok,
            ) = address(diamond).call(
                calls[i]
            );

            if (ok == true) {
                succeeded += 1;
            }
        }

        emit log_named_uint(
            "calls that went through",
            succeeded
        );

        Books memory afterCalls = _books();

        _assertSameBooks(
            afterCalls,
            beforeCalls
        );

        assertEq(
            diamond.totalSupply(),
            supplyBefore
        );

        assertEq(
            diamond.balanceOf(
                buyer
            ),
            buyerBefore
        );

        assertEq(
            diamond.balanceOf(
                outsider
            ),
            outsiderBefore
        );
    }
}

/**
 * @dev The one arrival that carries a book: a bridge sent before the span
 * and delivered inside it.
 */
contract DisarmSpanBridgeCarryProbeTest is CohortUplineCarryTest {

    function _sendThenDeliver(
        bool _insideSpan
    )
        internal
    {
        router.setRelayEnabled(
            false
        );

        _bridgeAs(
            user1,
            vaultA,
            SELECTOR_B,
            BRIDGE_AMOUNT
        );

        Client.Any2EVMMessage memory message = Client.Any2EVMMessage({
            messageId: bytes32(uint256(0x5A2)),
            sourceChainSelector: SELECTOR_A,
            sender: abi.encode(address(vaultA)),
            data: router.lastData(),
            destTokenAmounts: new Client.EVMTokenAmount[](0)
        });

        if (_insideSpan == true) {

            AdminFacet(address(vaultB)).pauseDeposits();

            AdminFacet(address(vaultB)).setCohortSyncEnabled(
                false
            );

            vm.expectRevert(
                WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector
            );

            vm.prank(
                address(router)
            );

            BridgeFacet(address(vaultB)).ccipReceive(
                message
            );

            AdminFacet(address(vaultB)).setCohortSyncEnabled(
                true
            );

            AdminFacet(address(vaultB)).unpauseDeposits();
        }

        vm.prank(
            address(router)
        );

        BridgeFacet(address(vaultB)).ccipReceive(
            message
        );

        vm.prank(
            address(0xD1)
        );

        _recorderOf(
            vaultB
        ).syncReferee(
            user1
        );
    }

    function test_span_bridgeArrivalWithBook_isRefusedAndLandsAfterRearm()
        public
    {
        _armBoth();

        _depositWithReferralOn(
            vaultA,
            user1,
            DEPOSIT,
            refA
        );

        uint256 snapshot = vm.snapshotState();

        _sendThenDeliver(
            true
        );

        _logDestination(
            "sent before the span, refused inside it, delivered after the re-arm",
            0
        );

        uint256 spanAttributed = _recorderOf(
            vaultB
        ).getAttributedContribution(
            user1
        );

        uint256 spanTracked = _recorderOf(
            vaultB
        ).getTrackedContribution(
            user1
        );

        uint256 spanDestinationScore = _recorderOf(
            vaultB
        ).getCohortScore(
            refA
        );

        uint256 spanSourceScore = _recorderOf(
            vaultA
        ).getCohortScore(
            refA
        );

        assertEq(
            vaultB.balanceOf(
                user1
            ),
            BRIDGE_AMOUNT
        );

        assertEq(
            spanAttributed,
            BRIDGE_AMOUNT
        );

        vm.revertToState(
            snapshot
        );

        _sendThenDeliver(
            false
        );

        _logDestination(
            "same bridge delivered on the armed vault",
            0
        );

        assertEq(
            _recorderOf(
                vaultB
            ).getAttributedContribution(
                user1
            ),
            spanAttributed
        );

        assertEq(
            _recorderOf(
                vaultB
            ).getTrackedContribution(
                user1
            ),
            spanTracked
        );

        assertEq(
            _recorderOf(
                vaultB
            ).getCohortScore(
                refA
            ),
            spanDestinationScore
        );

        assertEq(
            _recorderOf(
                vaultA
            ).getCohortScore(
                refA
            ),
            spanSourceScore
        );
    }
}

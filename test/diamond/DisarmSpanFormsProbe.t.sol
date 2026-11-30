// SPDX-License-Identifier: UNLICENSED

pragma solidity =0.8.36;

import {AdminFacet} from "../../src/diamond/vault/facets/AdminFacet.sol";
import {UserFacet} from "../../src/diamond/vault/facets/UserFacet.sol";
import {ReferralFacet} from "../../src/diamond/vault/facets/pending/ReferralFacet.sol";
import {Permit2UserFacet} from "../../src/diamond/vault/facets/Permit2UserFacet.sol";
import {Permit2ReferralFacet} from "../../src/diamond/vault/facets/pending/Permit2ReferralFacet.sol";
import {AutoCompoundFacet} from "../../src/diamond/vault/facets/AutoCompoundFacet.sol";
import {QueueJoinLeaveFacet} from "../../src/diamond/vault/facets/QueueJoinLeaveFacet.sol";
import {QueueFulfillFacet} from "../../src/diamond/vault/facets/QueueFulfillFacet.sol";
import {CohortRecorderFacet} from "../../src/diamond/vault/facets/pending/CohortRecorderFacet.sol";
import {MoveFacet} from "../../src/diamond/vault/facets/MoveFacet.sol";
import {WiseSovrenNodesDiamondErrors} from "../../src/diamond/vault/WiseSovrenNodesDiamondErrors.sol";

import {WiseSovrenNodesCohortTouchpointsTest} from "./WiseSovrenNodesCohortTouchpoints.t.sol";
import {WiseSovrenNodesCohortMoveRoundTripTest} from "./WiseSovrenNodesCohortMoveRoundTrip.t.sol";

/**
 * @dev Probe of a disarm that is NOT paused, one test per deposit and
 * compounding form: the form runs inside the disarm and again on the armed
 * vault from the same snapshot. Run with `--match-test test_span`.
 */
contract DisarmSpanFormsProbeTest is WiseSovrenNodesCohortTouchpointsTest {

    uint256 internal constant ADD = 1_000 * 1e6;

    uint256 internal queId;

    struct Outcome {
        uint256 balance;
        uint256 tracked;
        uint256 score;
    }

    function _stageForms()
        internal
    {
        _arm();

        _depositWithReferralAs(
            user1,
            DEPOSIT,
            refA
        );

        _depositAs(
            outsider,
            DEPOSIT
        );

        vm.prank(
            outsider
        );

        (
            ,
            queId
        ) = QueueJoinLeaveFacet(address(diamond)).joinQue(
            50 * 1e6,
            0
        );

        AutoCompoundFacet(address(diamond)).setAutoCompoundBot(
            bot,
            true
        );

        vm.prank(
            user1
        );

        AutoCompoundFacet(address(diamond)).setAutoCompoundAllowed(
            true
        );

        vm.warp(
            block.timestamp + 365 days
        );

        usd.mint(
            user1,
            ADD
        );

        vm.startPrank(
            user1
        );

        usd.approve(
            address(diamond),
            ADD
        );

        usd.approve(
            CANONICAL_PERMIT2,
            ADD
        );

        vm.stopPrank();
    }

    function _runForm(
        uint256 _form
    )
        internal
    {
        uint256 deadline = block.timestamp
            + 1 hours;

        if (_form == 14) {
            vm.prank(
                bot
            );

            AutoCompoundFacet(address(diamond)).compoundInterestOnBehalf(
                user1
            );

            return;
        }

        vm.startPrank(
            user1
        );

        if (_form == 0) {
            UserFacet(address(diamond)).deposit(
                ADD
            );
        } else if (_form == 1) {
            ReferralFacet(address(diamond)).depositWithReferral(
                ADD,
                refA
            );
        } else if (_form == 2) {
            UserFacet(address(diamond)).depositAndClaimInterest(
                ADD
            );
        } else if (_form == 3) {
            UserFacet(address(diamond)).depositAndCompoundInterest(
                ADD
            );
        } else if (_form == 4) {
            ReferralFacet(address(diamond)).depositAndClaimInterestWithReferral(
                ADD,
                refA
            );
        } else if (_form == 5) {
            ReferralFacet(address(diamond)).depositAndCompoundInterestWithReferral(
                ADD,
                refA
            );
        } else if (_form == 6) {
            Permit2UserFacet(address(diamond)).depositWithPermit2(
                ADD,
                1,
                deadline,
                hex""
            );
        } else if (_form == 7) {
            Permit2UserFacet(address(diamond)).depositAndClaimInterestWithPermit2(
                ADD,
                1,
                deadline,
                hex""
            );
        } else if (_form == 8) {
            Permit2UserFacet(address(diamond)).depositAndCompoundInterestWithPermit2(
                ADD,
                1,
                deadline,
                hex""
            );
        } else if (_form == 9) {
            Permit2ReferralFacet(address(diamond)).depositWithPermit2WithReferral(
                ADD,
                1,
                deadline,
                hex"",
                refA
            );
        } else if (_form == 10) {
            Permit2ReferralFacet(address(diamond)).depositAndClaimInterestWithPermit2WithReferral(
                ADD,
                1,
                deadline,
                hex"",
                refA
            );
        } else if (_form == 11) {
            Permit2ReferralFacet(address(diamond)).depositAndCompoundInterestWithPermit2WithReferral(
                ADD,
                1,
                deadline,
                hex"",
                refA
            );
        } else if (_form == 12) {
            UserFacet(address(diamond)).compoundInterest();
        } else if (_form == 13) {
            UserFacet(address(diamond)).claimInterestPartiallyAndCompound(
                1e6
            );
        } else {
            int256[] memory incentives = new int256[](1);

            uint256[] memory memberIds = new uint256[](1);

            memberIds[0] = queId;

            QueueFulfillFacet(address(diamond)).compoundInterestViaFulfillBulk(
                incentives,
                memberIds,
                new uint256[](0),
                0,
                0,
                type(uint256).max
            );
        }

        vm.stopPrank();
    }

    function _outcome()
        internal
        returns (Outcome memory outcome)
    {
        vm.prank(
            poker
        );

        _recorder().syncReferee(
            user1
        );

        outcome.balance = diamond.balanceOf(
            user1
        );

        outcome.tracked = _recorder().getTrackedContribution(
            user1
        );

        outcome.score = _recorder().getCohortScore(
            refA
        );
    }

    function _check(
        uint256 _form
    )
        internal
    {
        _stageForms();

        uint256 snapshot = vm.snapshotState();

        AdminFacet(address(diamond)).setCohortSyncEnabled(
            false
        );

        _runForm(
            _form
        );

        AdminFacet(address(diamond)).setCohortSyncEnabled(
            true
        );

        Outcome memory span = _outcome();

        vm.revertToState(
            snapshot
        );

        _runForm(
            _form
        );

        Outcome memory armed = _outcome();

        emit log_named_uint(
            "balance, both runs",
            span.balance
        );

        emit log_named_uint(
            "tracked after the disarm",
            span.tracked
        );

        emit log_named_uint(
            "tracked on the armed vault",
            armed.tracked
        );

        assertEq(
            span.balance,
            armed.balance
        );

        assertGt(
            span.balance,
            DEPOSIT
        );

        assertEq(
            span.tracked,
            DEPOSIT
        );

        assertEq(
            span.score,
            DEPOSIT
        );

        assertGt(
            armed.tracked,
            DEPOSIT
        );

        assertGt(
            armed.score,
            DEPOSIT
        );
    }

    function test_span_form_deposit()
        public
    {
        _check(
            0
        );
    }

    function test_span_form_depositWithReferral()
        public
    {
        _check(
            1
        );
    }

    function test_span_form_depositAndClaimInterest()
        public
    {
        _check(
            2
        );
    }

    function test_span_form_depositAndCompoundInterest()
        public
    {
        _check(
            3
        );
    }

    function test_span_form_depositAndClaimInterestWithReferral()
        public
    {
        _check(
            4
        );
    }

    function test_span_form_depositAndCompoundInterestWithReferral()
        public
    {
        _check(
            5
        );
    }

    function test_span_form_depositWithPermit2()
        public
    {
        _check(
            6
        );
    }

    function test_span_form_depositAndClaimInterestWithPermit2()
        public
    {
        _check(
            7
        );
    }

    function test_span_form_depositAndCompoundInterestWithPermit2()
        public
    {
        _check(
            8
        );
    }

    function test_span_form_depositWithPermit2WithReferral()
        public
    {
        _check(
            9
        );
    }

    function test_span_form_depositAndClaimInterestWithPermit2WithReferral()
        public
    {
        _check(
            10
        );
    }

    function test_span_form_depositAndCompoundInterestWithPermit2WithReferral()
        public
    {
        _check(
            11
        );
    }

    function test_span_form_compoundInterest()
        public
    {
        _check(
            12
        );
    }

    function test_span_form_claimInterestPartiallyAndCompound()
        public
    {
        _check(
            13
        );
    }

    function test_span_form_compoundInterestOnBehalf()
        public
    {
        _check(
            14
        );
    }

    function test_span_form_compoundInterestViaFulfillBulk()
        public
    {
        _check(
            15
        );
    }
}

/**
 * @dev A same chain move towards a disarmed destination: the move is
 * refused whole, and after the re-arm it plants the staged book as an
 * armed destination does.
 */
contract DisarmSpanMoveInProbeTest is WiseSovrenNodesCohortMoveRoundTripTest {

    function _attributedOnB()
        internal
        returns (uint256)
    {
        vm.prank(
            outsider
        );

        CohortRecorderFacet(address(vaultB)).syncReferee(
            user1
        );

        return CohortRecorderFacet(address(vaultB)).getAttributedContribution(
            user1
        );
    }

    function test_span_moveInWithBook_disarmedDestinationRefusesIt()
        public
    {
        _depositWithReferralOn(
            vaultA,
            user1,
            3_000 * 1e6,
            refA
        );

        uint256 snapshot = vm.snapshotState();

        AdminFacet(address(vaultB)).setCohortSyncEnabled(
            false
        );

        vm.expectRevert(
            WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector
        );

        vm.prank(
            user1
        );

        MoveFacet(address(vaultA)).moveBetweenVaults(
            address(vaultB),
            2_000 * 1e6
        );

        assertEq(
            vaultA.balanceOf(
                user1
            ),
            3_000 * 1e6
        );

        AdminFacet(address(vaultB)).setCohortSyncEnabled(
            true
        );

        _moveAs(
            user1,
            vaultA,
            vaultB,
            2_000 * 1e6
        );

        uint256 spanAttributed = _attributedOnB();

        uint256 spanBalance = vaultB.balanceOf(
            user1
        );

        vm.revertToState(
            snapshot
        );

        _moveAs(
            user1,
            vaultA,
            vaultB,
            2_000 * 1e6
        );

        uint256 armedAttributed = _attributedOnB();

        emit log_named_uint(
            "attributed after the refused move and the re-arm",
            spanAttributed
        );

        emit log_named_uint(
            "attributed on the armed destination",
            armedAttributed
        );

        assertEq(
            spanBalance,
            2_000 * 1e6
        );

        assertEq(
            spanAttributed,
            2_000 * 1e6
        );

        assertEq(
            armedAttributed,
            2_000 * 1e6
        );
    }
}

// SPDX-License-Identifier: UNLICENSED

pragma solidity =0.8.36;

import {Client} from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";

import {AdminFacet} from "../../src/diamond/vault/facets/AdminFacet.sol";
import {BridgeFacet} from "../../src/diamond/vault/facets/BridgeFacet.sol";
import {CohortWeeks} from "../../src/diamond/shared/pending/CohortWeeks.sol";
import {WiseSovrenNodesDiamondErrors} from "../../src/diamond/vault/WiseSovrenNodesDiamondErrors.sol";

import {WiseSovrenNodesCohortDivestTest} from "./WiseSovrenNodesCohortDivest.t.sol";
import {WiseSovrenNodesCohortBridgeCarryTest} from "./WiseSovrenNodesCohortBridgeCarry.t.sol";

/**
 * @dev Pins what a referrer's book does when a referee's shares leave
 * by a transfer: on an armed vault, inside a disarm span and after a
 * master burn. Run with `--match-test test_stakeLeaves`.
 */
contract CohortStakeLeaveTest is WiseSovrenNodesCohortDivestTest {

    function _logBook(
        string memory _label
    )
        internal
    {
        uint256 week0 = BASE_TIME
            / 1 weeks;

        emit log_string(
            _label
        );

        emit log_named_uint(
            "  tracked(referee)",
            _recorder().getTrackedContribution(
                referee
            )
        );

        emit log_named_uint(
            "  attributed(referee)",
            _recorder().getAttributedContribution(
                referee
            )
        );

        emit log_named_uint(
            "  score(referrer)",
            _recorder().getCohortScore(
                referrer
            )
        );

        for (uint256 i; i < 4; ++i) {
            emit log_named_uint(
                "  crumb year1 token seconds, week",
                CohortWeeks._laneY1(
                    _recorder().getCohortWeekCrumb(
                        referrer,
                        week0 + i
                    )
                )
            );
        }
    }

    function test_stakeLeaves_transferThenIdle_firstTouchBackdatesToTransfer()
        public
    {
        _stageReferee();

        vm.warp(
            BASE_TIME + 2 days
        );

        _transferAs(
            referee,
            sink,
            10_000 * ONE
        );

        assertEq(
            diamond.balanceOf(
                referee
            ),
            0
        );

        assertEq(
            _recorder().getTrackedContribution(
                referee
            ),
            10_000 * ONE
        );

        assertEq(
            _recorder().getAttributedContribution(
                referee
            ),
            10_000 * ONE
        );

        assertEq(
            _recorder().getCohortScore(
                referrer
            ),
            10_000 * ONE
        );

        vm.warp(
            BASE_TIME + 3 weeks + 2 days
        );

        _logBook(
            "three idle weeks after the transfer, nothing touched"
        );

        vm.prank(
            third
        );

        _recorder().advanceBook(
            referrer,
            104
        );

        _logBook(
            "after the first touch (a stranger's advanceBook on the referrer)"
        );

        uint256 parkWeek = BASE_TIME
            / 1 weeks;

        assertEq(
            _recorder().getTrackedContribution(
                referee
            ),
            0
        );

        assertEq(
            _recorder().getAttributedContribution(
                referee
            ),
            0
        );

        assertEq(
            _recorder().getCohortScore(
                referrer
            ),
            0
        );

        assertEq(
            CohortWeeks._laneY1(
                _recorder().getCohortWeekCrumb(
                    referrer,
                    parkWeek
                )
            ),
            10_000 * ONE * 2 days
        );

        for (uint256 i = 1; i < 4; ++i) {
            assertEq(
                _recorder().getCohortWeekCrumb(
                    referrer,
                    parkWeek + i
                ),
                0
            );
        }
    }

    function test_stakeLeaves_masterDisarmSpan_transferInsideSpan_reverts()
        public
    {
        _stageReferee();

        vm.warp(
            BASE_TIME + 1 days
        );

        AdminFacet(address(diamond)).setCohortSyncEnabled(
            false
        );

        vm.expectRevert(
            WiseSovrenNodesDiamondErrors.CohortSyncDisabled.selector
        );

        vm.prank(
            referee
        );

        diamond.transfer(
            sink,
            10_000 * ONE
        );

        vm.warp(
            BASE_TIME + 2 days
        );

        AdminFacet(address(diamond)).setCohortSyncEnabled(
            true
        );

        vm.warp(
            BASE_TIME + 3 weeks + 2 days
        );

        vm.prank(
            third
        );

        _recorder().syncReferee(
            referee
        );

        _logBook(
            "disarm, transfer refused, re-arm, three weeks, synced: the stake is still held"
        );

        assertEq(
            diamond.balanceOf(
                referee
            ),
            10_000 * ONE
        );

        assertEq(
            _recorder().getTrackedContribution(
                referee
            ),
            10_000 * ONE
        );
    }

    function test_stakeLeaves_masterBurnSupply_noClampUntilPoke()
        public
    {
        _stageReferee();

        vm.warp(
            BASE_TIME + 2 days
        );

        AdminFacet(address(diamond)).burnSupply(
            referee,
            10_000 * ONE
        );

        vm.warp(
            BASE_TIME + 3 weeks + 2 days
        );

        vm.prank(
            third
        );

        _recorder().advanceBook(
            referrer,
            104
        );

        _logBook(
            "master burnSupply, three weeks, referrer book advanced, referee never touched"
        );

        vm.prank(
            third
        );

        _recorder().syncReferee(
            referee
        );

        _logBook(
            "after a permissionless syncReferee(referee)"
        );
    }

    function _state(
        string memory _label
    )
        internal
    {
        emit log_string(
            _label
        );

        emit log_named_uint(
            "  balance(referee)",
            diamond.balanceOf(
                referee
            )
        );

        emit log_named_uint(
            "  tracked(referee)",
            _recorder().getTrackedContribution(
                referee
            )
        );

        emit log_named_uint(
            "  attributed(referee)",
            _recorder().getAttributedContribution(
                referee
            )
        );

        emit log_named_uint(
            "  score(referrer)",
            _recorder().getCohortScore(
                referrer
            )
        );
    }

    function _advanceReferrer()
        internal
    {
        vm.prank(
            third
        );

        _recorder().advanceBook(
            referrer,
            104
        );
    }

    function test_stakeLeaves_probe_transferOutThenRedeposit()
        public
    {
        _stageReferee();

        vm.warp(
            BASE_TIME + 2 days
        );

        _transferAs(
            referee,
            sink,
            10_000 * ONE
        );

        _state(
            "after the transfer out (parked)"
        );

        vm.warp(
            BASE_TIME + 3 days
        );

        _plainDepositAs(
            referee,
            10_000 * ONE
        );

        _state(
            "after the referee deposits 10,000 again, first touch after the park"
        );

        vm.warp(
            BASE_TIME + 3 weeks
        );

        _advanceReferrer();

        _state(
            "three weeks later, referrer book advanced"
        );

        _pokeAs(
            third,
            referee
        );

        _state(
            "after syncReferee(referee)"
        );
    }

    function test_stakeLeaves_probe_sharesComeBack()
        public
    {
        _stageReferee();

        vm.warp(
            BASE_TIME + 2 days
        );

        _transferAs(
            referee,
            sink,
            10_000 * ONE
        );

        vm.warp(
            BASE_TIME + 3 days
        );

        _transferAs(
            sink,
            referee,
            10_000 * ONE
        );

        _state(
            "sink sent the shares back, first touch after the park"
        );

        vm.warp(
            BASE_TIME + 3 weeks
        );

        _advanceReferrer();

        _pokeAs(
            third,
            referee
        );

        _state(
            "three weeks later, advanced and synced"
        );
    }

    function test_stakeLeaves_probe_twoSendersBackToBack()
        public
    {
        _stageReferee();

        _depositWithReferralAs(
            second,
            7_000 * ONE,
            referrer
        );

        vm.warp(
            BASE_TIME + 2 days
        );

        _transferAs(
            referee,
            sink,
            10_000 * ONE
        );

        _transferAs(
            second,
            sink,
            7_000 * ONE
        );

        _state(
            "both referees sent everything away in one block"
        );

        emit log_named_uint(
            "  tracked(second)",
            _recorder().getTrackedContribution(
                second
            )
        );

        vm.warp(
            BASE_TIME + 3 weeks
        );

        _advanceReferrer();

        _state(
            "three weeks later, referrer book advanced, nobody synced by hand"
        );

        emit log_named_uint(
            "  tracked(second)",
            _recorder().getTrackedContribution(
                second
            )
        );

        emit log_named_uint(
            "  attributed(second)",
            _recorder().getAttributedContribution(
                second
            )
        );
    }

    function test_stakeLeaves_probe_spenderTransferFrom()
        public
    {
        _stageReferee();

        vm.prank(
            referee
        );

        diamond.approve(
            spender,
            10_000 * ONE
        );

        vm.warp(
            BASE_TIME + 2 days
        );

        vm.prank(
            spender
        );

        diamond.transferFrom(
            referee,
            sink,
            10_000 * ONE
        );

        vm.warp(
            BASE_TIME + 3 weeks
        );

        _advanceReferrer();

        _state(
            "transferFrom by a spender, three weeks, referrer book advanced"
        );
    }

    function test_stakeLeaves_probe_sinkDepositsAfterReceiving()
        public
    {
        _stageReferee();

        vm.warp(
            BASE_TIME + 2 days
        );

        _transferAs(
            referee,
            sink,
            10_000 * ONE
        );

        vm.warp(
            BASE_TIME + 1 weeks
        );

        _depositWithReferralAs(
            sink,
            1 * ONE,
            referrer
        );

        _state(
            "the recipient deposits 1 with the same referrer one week later"
        );

        emit log_named_uint(
            "  balance(sink)",
            diamond.balanceOf(
                sink
            )
        );

        emit log_named_uint(
            "  tracked(sink)",
            _recorder().getTrackedContribution(
                sink
            )
        );

        emit log_named_uint(
            "  attributed(sink)",
            _recorder().getAttributedContribution(
                sink
            )
        );
    }
}

/**
 * @dev Pins what a bridge arrival does with the carried book when the
 * referrer has a long upline on the destination. A long referrer chain
 * above the carried referrer on the destination registry makes the merge inside
 * `ccipReceive` revert on the cycle walk gas floor; the vault swallows the
 * revert, the mint stands and the carried book is dropped.
 */
contract CohortUplineCarryTest is WiseSovrenNodesCohortBridgeCarryTest {

    uint256 internal constant ARMED_BRIDGE_GAS = 5_000_000;

    function _buildUplineOnB(
        uint256 _depth
    )
        internal
    {
        address lower = refA;

        for (uint256 i; i < _depth; ++i) {

            address upper = address(
                uint160(0x500000 + i)
            );

            vm.prank(
                address(vaultB)
            );

            registryB.assignReferrer(
                lower,
                upper
            );

            lower = upper;
        }
    }

    function _bridgeAndDeliverCapped(
        bool _expectBookDropped
    )
        internal
        returns (uint256 gasUsed)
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
            messageId: bytes32(uint256(0xC1A1)),
            sourceChainSelector: SELECTOR_A,
            sender: abi.encode(address(vaultA)),
            data: router.lastData(),
            destTokenAmounts: new Client.EVMTokenAmount[](0)
        });

        vm.cool(
            address(registryB)
        );

        if (_expectBookDropped == true) {

            vm.expectEmit(
                true,
                true,
                false,
                true,
                address(vaultB)
            );

            emit CohortBridgeCarryBookDropped(
                user1,
                SELECTOR_A,
                refA,
                BRIDGE_AMOUNT,
                0,
                0
            );
        }

        vm.prank(
            address(router)
        );

        uint256 gasBefore = gasleft();

        BridgeFacet(address(vaultB)).ccipReceive{gas: ARMED_BRIDGE_GAS}(
            message
        );

        gasUsed = gasBefore
            - gasleft();
    }

    function _logDestination(
        string memory _label,
        uint256 _gasUsed
    )
        internal
    {
        emit log_string(
            _label
        );

        emit log_named_uint(
            "  ccipReceive gas used",
            _gasUsed
        );

        emit log_named_uint(
            "  source score(refA)",
            _recorderOf(
                vaultA
            ).getCohortScore(
                refA
            )
        );

        emit log_named_uint(
            "  destination balance(user1)",
            vaultB.balanceOf(
                user1
            )
        );

        emit log_named_uint(
            "  destination tracked(user1)",
            _recorderOf(
                vaultB
            ).getTrackedContribution(
                user1
            )
        );

        emit log_named_uint(
            "  destination attributed(user1)",
            _recorderOf(
                vaultB
            ).getAttributedContribution(
                user1
            )
        );

        emit log_named_uint(
            "  destination score(refA)",
            _recorderOf(
                vaultB
            ).getCohortScore(
                refA
            )
        );

        emit log_named_address(
            "  destination registry referrerOf(user1)",
            registryB.referrerOf(
                user1
            )
        );
    }

    function test_uplineCarry_control_shortUpline_carryApplies()
        public
    {
        _armBoth();

        _depositWithReferralOn(
            vaultA,
            user1,
            DEPOSIT,
            refA
        );

        _buildUplineOnB(
            5
        );

        uint256 gasUsed = _bridgeAndDeliverCapped(
            false
        );

        _logDestination(
            "upline of 5 above the referrer on the destination",
            gasUsed
        );

        assertEq(
            _recorderOf(
                vaultB
            ).getAttributedContribution(
                user1
            ),
            BRIDGE_AMOUNT
        );

        assertEq(
            _recorderOf(
                vaultB
            ).getCohortScore(
                refA
            ),
            BRIDGE_AMOUNT
        );
    }

    function test_uplineCarry_deepUpline_pairKnownOnDestination_deliveryRevertsUntilMoreGas()
        public
    {
        _armBoth();

        _depositWithReferralOn(
            vaultA,
            user1,
            DEPOSIT,
            refA
        );

        vm.prank(
            address(vaultB)
        );

        registryB.assignReferrer(
            user1,
            refA
        );

        _buildUplineOnB(
            2_600
        );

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
            messageId: bytes32(uint256(0xC1A2)),
            sourceChainSelector: SELECTOR_A,
            sender: abi.encode(address(vaultA)),
            data: router.lastData(),
            destTokenAmounts: new Client.EVMTokenAmount[](0)
        });

        vm.cool(
            address(registryB)
        );

        vm.expectRevert(
            abi.encodeWithSelector(
                WiseSovrenNodesDiamondErrors.CohortBridgeInOutOfGas.selector,
                user1,
                SELECTOR_A
            )
        );

        vm.prank(
            address(router)
        );

        BridgeFacet(address(vaultB)).ccipReceive{gas: ARMED_BRIDGE_GAS}(
            message
        );

        assertEq(
            vaultB.balanceOf(
                user1
            ),
            0
        );

        vm.cool(
            address(registryB)
        );

        vm.prank(
            address(router)
        );

        uint256 gasBefore = gasleft();

        BridgeFacet(address(vaultB)).ccipReceive{gas: 12_000_000}(
            message
        );

        _logDestination(
            "upline of 2,600, pair known on the destination: 5M delivery reverted, 12M re-execution",
            gasBefore - gasleft()
        );

        assertEq(
            vaultB.balanceOf(
                user1
            ),
            BRIDGE_AMOUNT
        );

        assertEq(
            _recorderOf(
                vaultB
            ).getCohortScore(
                refA
            ),
            BRIDGE_AMOUNT
        );
    }

    function test_uplineCarry_deepUpline_mergeWithUncappedGas_succeeds()
        public
    {
        _armBoth();

        _depositWithReferralOn(
            vaultA,
            user1,
            DEPOSIT,
            refA
        );

        _buildUplineOnB(
            2_600
        );

        (
            ,
            uint256 assignedAt,
            uint256 rank
        ) = registryA.getReferrerPair(
            user1
        );

        vm.cool(
            address(registryB)
        );

        vm.prank(
            address(vaultB)
        );

        uint256 gasBefore = gasleft();

        registryB.mergeReferrer(
            user1,
            refA,
            assignedAt,
            rank
        );

        emit log_named_uint(
            "merge gas at upline 2,600, uncapped",
            gasBefore - gasleft()
        );

        assertEq(
            registryB.referrerOf(
                user1
            ),
            refA
        );
    }

    function test_uplineCarry_deepUplineOnDestination_mergeRefused_bookDropped()
        public
    {
        _armBoth();

        _depositWithReferralOn(
            vaultA,
            user1,
            DEPOSIT,
            refA
        );

        _buildUplineOnB(
            2_600
        );

        uint256 gasUsed = _bridgeAndDeliverCapped(
            true
        );

        _logDestination(
            "upline of 2,600 above the referrer on the destination",
            gasUsed
        );

        assertEq(
            _recorderOf(
                vaultA
            ).getCohortScore(
                refA
            ),
            DEPOSIT - BRIDGE_AMOUNT
        );

        assertEq(
            vaultB.balanceOf(
                user1
            ),
            BRIDGE_AMOUNT
        );

        assertEq(
            _recorderOf(
                vaultB
            ).getTrackedContribution(
                user1
            ),
            BRIDGE_AMOUNT
        );

        assertEq(
            _recorderOf(
                vaultB
            ).getAttributedContribution(
                user1
            ),
            0
        );

        assertEq(
            _recorderOf(
                vaultB
            ).getCohortScore(
                refA
            ),
            0
        );

        assertEq(
            registryB.referrerOf(
                user1
            ),
            address(0)
        );
    }
}

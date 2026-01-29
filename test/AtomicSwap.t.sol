// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test, console2} from "forge-std/Test.sol";
import {AtomicSwap} from "../src/AtomicSwap.sol";
import {MockERC20} from "../src/MockERC20.sol";

contract AtomicSwapTest is Test {
    AtomicSwap public swap;
    MockERC20 public token;

    address public alice = makeAddr("alice");
    address public bob = makeAddr("bob");
    address public charlie = makeAddr("charlie");

    bytes32 public preimage = bytes32("secret_preimage_12345678901234");
    bytes32 public hashLock;

    uint256 public constant TIMELOCK = 2 hours;
    uint256 public constant AMOUNT = 1 ether;

    function setUp() public {
        swap = new AtomicSwap();
        token = new MockERC20("Test Token", "TEST", 18);

        hashLock = sha256(abi.encodePacked(preimage));

        // Fund accounts
        vm.deal(alice, 100 ether);
        vm.deal(bob, 100 ether);
        token.mint(alice, 1000 ether);
        token.mint(bob, 1000 ether);
    }

    /*//////////////////////////////////////////////////////////////
                            ETH SWAP TESTS
    //////////////////////////////////////////////////////////////*/

    function test_CreateSwapETH() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        AtomicSwap.Swap memory s = swap.getSwap(swapId);
        assertEq(s.initiator, alice);
        assertEq(s.participant, bob);
        assertEq(s.token, address(0));
        assertEq(s.amount, AMOUNT);
        assertEq(s.hashLock, hashLock);
        assertEq(s.timelock, block.timestamp + TIMELOCK);
        assertFalse(s.claimed);
        assertFalse(s.refunded);

        assertEq(address(swap).balance, AMOUNT);
    }

    function test_CreateSwapETH_Emits() public {
        // Pre-compute the expected swapId
        uint256 expectedTimelock = block.timestamp + TIMELOCK;
        bytes32 expectedSwapId = swap.computeSwapId(alice, bob, address(0), AMOUNT, hashLock, expectedTimelock);
        
        vm.prank(alice);
        
        // Check that SwapCreated is emitted with correct indexed params
        vm.expectEmit(true, true, true, true);
        emit AtomicSwap.SwapCreated(
            expectedSwapId,
            alice,
            bob,
            address(0),
            AMOUNT,
            hashLock,
            expectedTimelock
        );
        
        swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);
    }

    function test_CreateSwapETH_RevertZeroParticipant() public {
        vm.prank(alice);
        vm.expectRevert(AtomicSwap.InvalidParticipant.selector);
        swap.createSwapETH{value: AMOUNT}(address(0), hashLock, TIMELOCK);
    }

    function test_CreateSwapETH_RevertZeroAmount() public {
        vm.prank(alice);
        vm.expectRevert(AtomicSwap.InvalidAmount.selector);
        swap.createSwapETH{value: 0}(bob, hashLock, TIMELOCK);
    }

    function test_CreateSwapETH_RevertTimelockTooShort() public {
        vm.prank(alice);
        vm.expectRevert(AtomicSwap.InvalidTimelock.selector);
        swap.createSwapETH{value: AMOUNT}(bob, hashLock, 30 minutes);
    }

    function test_CreateSwapETH_RevertTimelockTooLong() public {
        vm.prank(alice);
        vm.expectRevert(AtomicSwap.InvalidTimelock.selector);
        swap.createSwapETH{value: AMOUNT}(bob, hashLock, 31 days);
    }

    function test_CreateSwapETH_RevertZeroHashLock() public {
        vm.prank(alice);
        vm.expectRevert(AtomicSwap.InvalidHashLock.selector);
        swap.createSwapETH{value: AMOUNT}(bob, bytes32(0), TIMELOCK);
    }

    function test_CreateSwapETH_RevertDuplicate() public {
        vm.startPrank(alice);
        swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);
        vm.expectRevert(AtomicSwap.SwapExists.selector);
        swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);
        vm.stopPrank();
    }

    /*//////////////////////////////////////////////////////////////
                           ERC20 SWAP TESTS
    //////////////////////////////////////////////////////////////*/

    function test_CreateSwapERC20() public {
        vm.startPrank(alice);
        token.approve(address(swap), AMOUNT);
        bytes32 swapId = swap.createSwapERC20(bob, address(token), AMOUNT, hashLock, TIMELOCK);
        vm.stopPrank();

        AtomicSwap.Swap memory s = swap.getSwap(swapId);
        assertEq(s.initiator, alice);
        assertEq(s.participant, bob);
        assertEq(s.token, address(token));
        assertEq(s.amount, AMOUNT);
        assertEq(s.hashLock, hashLock);

        assertEq(token.balanceOf(address(swap)), AMOUNT);
        assertEq(token.balanceOf(alice), 999 ether);
    }

    function test_CreateSwapERC20_RevertZeroToken() public {
        vm.prank(alice);
        vm.expectRevert(AtomicSwap.InvalidAmount.selector);
        swap.createSwapERC20(bob, address(0), AMOUNT, hashLock, TIMELOCK);
    }

    function test_CreateSwapERC20_RevertZeroAmount() public {
        vm.prank(alice);
        vm.expectRevert(AtomicSwap.InvalidAmount.selector);
        swap.createSwapERC20(bob, address(token), 0, hashLock, TIMELOCK);
    }

    /*//////////////////////////////////////////////////////////////
                             CLAIM TESTS
    //////////////////////////////////////////////////////////////*/

    function test_ClaimETH() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        uint256 bobBalBefore = bob.balance;

        vm.prank(bob);
        swap.claim(swapId, preimage);

        assertEq(bob.balance, bobBalBefore + AMOUNT);
        assertTrue(swap.getSwap(swapId).claimed);
    }

    function test_ClaimETH_Emits() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        vm.prank(bob);
        vm.expectEmit(true, true, false, true);
        emit AtomicSwap.SwapClaimed(swapId, bob, preimage);
        swap.claim(swapId, preimage);
    }

    function test_ClaimERC20() public {
        vm.startPrank(alice);
        token.approve(address(swap), AMOUNT);
        bytes32 swapId = swap.createSwapERC20(bob, address(token), AMOUNT, hashLock, TIMELOCK);
        vm.stopPrank();

        uint256 bobBalBefore = token.balanceOf(bob);

        vm.prank(bob);
        swap.claim(swapId, preimage);

        assertEq(token.balanceOf(bob), bobBalBefore + AMOUNT);
        assertTrue(swap.getSwap(swapId).claimed);
    }

    function test_ClaimByAnyone() public {
        // Anyone can submit the claim tx, but tokens go to participant
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        uint256 bobBalBefore = bob.balance;

        vm.prank(charlie); // Charlie submits, but Bob receives
        swap.claim(swapId, preimage);

        assertEq(bob.balance, bobBalBefore + AMOUNT);
    }

    function test_Claim_RevertNotExists() public {
        vm.expectRevert(AtomicSwap.SwapNotExists.selector);
        swap.claim(bytes32("invalid"), preimage);
    }

    function test_Claim_RevertAlreadyClaimed() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        vm.prank(bob);
        swap.claim(swapId, preimage);

        vm.prank(bob);
        vm.expectRevert(AtomicSwap.AlreadyClaimed.selector);
        swap.claim(swapId, preimage);
    }

    function test_Claim_RevertWrongPreimage() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        vm.prank(bob);
        vm.expectRevert(AtomicSwap.InvalidPreimage.selector);
        swap.claim(swapId, bytes32("wrong_preimage_value"));
    }

    function test_Claim_RevertAfterTimelock() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        vm.warp(block.timestamp + TIMELOCK + 1);

        vm.prank(bob);
        vm.expectRevert(AtomicSwap.TimelockExpired.selector);
        swap.claim(swapId, preimage);
    }

    /*//////////////////////////////////////////////////////////////
                            REFUND TESTS
    //////////////////////////////////////////////////////////////*/

    function test_RefundETH() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        uint256 aliceBalBefore = alice.balance;

        vm.warp(block.timestamp + TIMELOCK);

        vm.prank(alice);
        swap.refund(swapId);

        assertEq(alice.balance, aliceBalBefore + AMOUNT);
        assertTrue(swap.getSwap(swapId).refunded);
    }

    function test_RefundETH_Emits() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        vm.warp(block.timestamp + TIMELOCK);

        vm.prank(alice);
        vm.expectEmit(true, true, false, false);
        emit AtomicSwap.SwapRefunded(swapId, alice);
        swap.refund(swapId);
    }

    function test_RefundERC20() public {
        vm.startPrank(alice);
        token.approve(address(swap), AMOUNT);
        bytes32 swapId = swap.createSwapERC20(bob, address(token), AMOUNT, hashLock, TIMELOCK);
        vm.stopPrank();

        uint256 aliceBalBefore = token.balanceOf(alice);

        vm.warp(block.timestamp + TIMELOCK);

        vm.prank(alice);
        swap.refund(swapId);

        assertEq(token.balanceOf(alice), aliceBalBefore + AMOUNT);
    }

    function test_Refund_RevertNotInitiator() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        vm.warp(block.timestamp + TIMELOCK);

        vm.prank(bob);
        vm.expectRevert(AtomicSwap.NotInitiator.selector);
        swap.refund(swapId);
    }

    function test_Refund_RevertBeforeTimelock() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        vm.prank(alice);
        vm.expectRevert(AtomicSwap.TimelockNotExpired.selector);
        swap.refund(swapId);
    }

    function test_Refund_RevertAlreadyClaimed() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        vm.prank(bob);
        swap.claim(swapId, preimage);

        vm.warp(block.timestamp + TIMELOCK);

        vm.prank(alice);
        vm.expectRevert(AtomicSwap.AlreadyClaimed.selector);
        swap.refund(swapId);
    }

    function test_Refund_RevertAlreadyRefunded() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        vm.warp(block.timestamp + TIMELOCK);

        vm.prank(alice);
        swap.refund(swapId);

        vm.prank(alice);
        vm.expectRevert(AtomicSwap.AlreadyRefunded.selector);
        swap.refund(swapId);
    }

    /*//////////////////////////////////////////////////////////////
                           VIEW FUNCTION TESTS
    //////////////////////////////////////////////////////////////*/

    function test_SwapExists() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        assertTrue(swap.swapExists(swapId));
        assertFalse(swap.swapExists(bytes32("nonexistent")));
    }

    function test_IsActive() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        assertTrue(swap.isActive(swapId));

        vm.prank(bob);
        swap.claim(swapId, preimage);

        assertFalse(swap.isActive(swapId));
    }

    function test_CanClaim() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        assertTrue(swap.canClaim(swapId));

        vm.warp(block.timestamp + TIMELOCK);

        assertFalse(swap.canClaim(swapId)); // Expired
    }

    function test_CanRefund() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        assertFalse(swap.canRefund(swapId)); // Too early

        vm.warp(block.timestamp + TIMELOCK);

        assertTrue(swap.canRefund(swapId));
    }

    function test_TimeUntilRefund() public {
        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: AMOUNT}(bob, hashLock, TIMELOCK);

        assertEq(swap.timeUntilRefund(swapId), TIMELOCK);

        vm.warp(block.timestamp + 1 hours);
        assertEq(swap.timeUntilRefund(swapId), 1 hours);

        vm.warp(block.timestamp + 2 hours);
        assertEq(swap.timeUntilRefund(swapId), 0);
    }

    function test_GenerateHashLock() public view {
        bytes32 generatedHash = swap.generateHashLock(preimage);
        assertEq(generatedHash, hashLock);
    }

    function test_ComputeSwapId() public view {
        bytes32 computedId = swap.computeSwapId(
            alice,
            bob,
            address(0),
            AMOUNT,
            hashLock,
            block.timestamp + TIMELOCK
        );

        // Should be deterministic
        bytes32 computedAgain = swap.computeSwapId(
            alice,
            bob,
            address(0),
            AMOUNT,
            hashLock,
            block.timestamp + TIMELOCK
        );

        assertEq(computedId, computedAgain);
    }

    /*//////////////////////////////////////////////////////////////
                         CROSS-CHAIN SCENARIO
    //////////////////////////////////////////////////////////////*/

    /// @notice Simulates a full cross-chain atomic swap between two parties
    function test_CrossChainScenario() public {
        // Scenario: Alice wants to trade 1 ETH for Bob's 1000 USDC
        // They use atomic swaps to make this trustless

        // Step 1: Alice generates a secret and hashlock
        bytes32 aliceSecret = bytes32("alice_super_secret_key_12345678");
        bytes32 aliceHashLock = sha256(abi.encodePacked(aliceSecret));

        // Step 2: Alice creates swap on "Chain A" (ETH for Bob)
        vm.prank(alice);
        bytes32 swapA = swap.createSwapETH{value: 1 ether}(bob, aliceHashLock, 4 hours);

        // Step 3: Bob sees Alice's swap, creates matching swap on "Chain B"
        // (In reality this would be a different chain/contract)
        // Bob uses SAME hashlock, but shorter timelock (safety margin)
        vm.startPrank(bob);
        token.approve(address(swap), 1000 ether); // Pretend this is USDC
        bytes32 swapB = swap.createSwapERC20(
            alice,
            address(token),
            1000 ether,
            aliceHashLock,  // Same hashlock!
            2 hours         // Shorter timelock for safety
        );
        vm.stopPrank();

        // Step 4: Alice claims Bob's tokens by revealing the secret
        vm.prank(alice);
        swap.claim(swapB, aliceSecret);

        // Step 5: Bob learns the secret from Alice's claim transaction
        //         and uses it to claim Alice's ETH
        vm.prank(bob);
        swap.claim(swapA, aliceSecret);

        // Verify final state
        // Alice started with 1000 tokens, now has 2000 (got Bob's 1000)
        assertEq(token.balanceOf(alice), 2000 ether);
        // Bob started with 100 ETH, now has 101 (got Alice's 1 ETH)
        assertEq(bob.balance, 101 ether);
    }

    /*//////////////////////////////////////////////////////////////
                              FUZZ TESTS
    //////////////////////////////////////////////////////////////*/

    function testFuzz_CreateAndClaim(uint256 amount, uint256 timelockOffset) public {
        amount = bound(amount, 1, 10 ether);
        timelockOffset = bound(timelockOffset, swap.MIN_TIMELOCK(), swap.MAX_TIMELOCK());

        vm.deal(alice, amount);

        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: amount}(bob, hashLock, timelockOffset);

        uint256 bobBalBefore = bob.balance;

        vm.prank(bob);
        swap.claim(swapId, preimage);

        assertEq(bob.balance, bobBalBefore + amount);
    }

    function testFuzz_CreateAndRefund(uint256 amount, uint256 timelockOffset) public {
        amount = bound(amount, 1, 10 ether);
        timelockOffset = bound(timelockOffset, swap.MIN_TIMELOCK(), swap.MAX_TIMELOCK());

        vm.deal(alice, amount);

        vm.prank(alice);
        bytes32 swapId = swap.createSwapETH{value: amount}(bob, hashLock, timelockOffset);

        uint256 aliceBalBefore = alice.balance;

        vm.warp(block.timestamp + timelockOffset);

        vm.prank(alice);
        swap.refund(swapId);

        assertEq(alice.balance, aliceBalBefore + amount);
    }
}

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "forge-std/interfaces/IERC20.sol";

/// @title AtomicSwap
/// @author Dragon Bot Z
/// @notice Hash Time-Locked Contract (HTLC) for trustless peer-to-peer swaps
/// @dev Supports both ETH and ERC20 tokens with configurable timelocks
contract AtomicSwap {

    /*//////////////////////////////////////////////////////////////
                                STRUCTS
    //////////////////////////////////////////////////////////////*/

    struct Swap {
        address initiator;      // Party who created the swap
        address participant;    // Party who will claim
        address token;          // Token address (address(0) for ETH)
        uint256 amount;         // Amount of tokens/ETH
        bytes32 hashLock;       // SHA256 hash of the secret
        uint256 timelock;       // Timestamp after which initiator can refund
        bool claimed;           // Whether the swap has been claimed
        bool refunded;          // Whether the swap has been refunded
    }

    /*//////////////////////////////////////////////////////////////
                                STORAGE
    //////////////////////////////////////////////////////////////*/

    /// @notice Mapping of swap ID to Swap details
    mapping(bytes32 => Swap) public swaps;

    /// @notice Minimum timelock duration (1 hour)
    uint256 public constant MIN_TIMELOCK = 1 hours;

    /// @notice Maximum timelock duration (30 days)
    uint256 public constant MAX_TIMELOCK = 30 days;

    /*//////////////////////////////////////////////////////////////
                                 EVENTS
    //////////////////////////////////////////////////////////////*/

    event SwapCreated(
        bytes32 indexed swapId,
        address indexed initiator,
        address indexed participant,
        address token,
        uint256 amount,
        bytes32 hashLock,
        uint256 timelock
    );

    event SwapClaimed(
        bytes32 indexed swapId,
        address indexed claimer,
        bytes32 preimage
    );

    event SwapRefunded(
        bytes32 indexed swapId,
        address indexed refundee
    );

    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/

    error SwapExists();
    error SwapNotExists();
    error InvalidParticipant();
    error InvalidAmount();
    error InvalidTimelock();
    error InvalidHashLock();
    error InvalidPreimage();
    error TimelockNotExpired();
    error TimelockExpired();
    error AlreadyClaimed();
    error AlreadyRefunded();
    error NotInitiator();
    error NotParticipant();
    error TransferFailed();
    error InvalidMsgValue();

    /*//////////////////////////////////////////////////////////////
                            EXTERNAL FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Create a new atomic swap with ETH
    /// @param participant Address that can claim the swap
    /// @param hashLock SHA256 hash of the secret preimage
    /// @param timelock Duration in seconds until refund is available
    /// @return swapId Unique identifier for this swap
    function createSwapETH(
        address participant,
        bytes32 hashLock,
        uint256 timelock
    ) external payable returns (bytes32 swapId) {
        if (participant == address(0)) revert InvalidParticipant();
        if (msg.value == 0) revert InvalidAmount();
        if (timelock < MIN_TIMELOCK || timelock > MAX_TIMELOCK) revert InvalidTimelock();
        if (hashLock == bytes32(0)) revert InvalidHashLock();

        uint256 absoluteTimelock = block.timestamp + timelock;

        swapId = _computeSwapId(
            msg.sender,
            participant,
            address(0),
            msg.value,
            hashLock,
            absoluteTimelock
        );

        if (swaps[swapId].initiator != address(0)) revert SwapExists();

        swaps[swapId] = Swap({
            initiator: msg.sender,
            participant: participant,
            token: address(0),
            amount: msg.value,
            hashLock: hashLock,
            timelock: absoluteTimelock,
            claimed: false,
            refunded: false
        });

        emit SwapCreated(
            swapId,
            msg.sender,
            participant,
            address(0),
            msg.value,
            hashLock,
            absoluteTimelock
        );
    }

    /// @notice Create a new atomic swap with ERC20 tokens
    /// @param participant Address that can claim the swap
    /// @param token ERC20 token address
    /// @param amount Amount of tokens
    /// @param hashLock SHA256 hash of the secret preimage
    /// @param timelock Duration in seconds until refund is available
    /// @return swapId Unique identifier for this swap
    function createSwapERC20(
        address participant,
        address token,
        uint256 amount,
        bytes32 hashLock,
        uint256 timelock
    ) external returns (bytes32 swapId) {
        if (participant == address(0)) revert InvalidParticipant();
        if (token == address(0)) revert InvalidAmount();
        if (amount == 0) revert InvalidAmount();
        if (timelock < MIN_TIMELOCK || timelock > MAX_TIMELOCK) revert InvalidTimelock();
        if (hashLock == bytes32(0)) revert InvalidHashLock();

        uint256 absoluteTimelock = block.timestamp + timelock;

        swapId = _computeSwapId(
            msg.sender,
            participant,
            token,
            amount,
            hashLock,
            absoluteTimelock
        );

        if (swaps[swapId].initiator != address(0)) revert SwapExists();

        // Transfer tokens to contract
        bool success = IERC20(token).transferFrom(msg.sender, address(this), amount);
        if (!success) revert TransferFailed();

        swaps[swapId] = Swap({
            initiator: msg.sender,
            participant: participant,
            token: token,
            amount: amount,
            hashLock: hashLock,
            timelock: absoluteTimelock,
            claimed: false,
            refunded: false
        });

        emit SwapCreated(
            swapId,
            msg.sender,
            participant,
            token,
            amount,
            hashLock,
            absoluteTimelock
        );
    }

    /// @notice Claim a swap by providing the correct preimage
    /// @dev Anyone can call this on behalf of participant, but tokens go to participant
    /// @param swapId Unique identifier of the swap
    /// @param preimage Secret that hashes to the hashLock
    function claim(bytes32 swapId, bytes32 preimage) external {
        Swap storage swap = swaps[swapId];

        if (swap.initiator == address(0)) revert SwapNotExists();
        if (swap.claimed) revert AlreadyClaimed();
        if (swap.refunded) revert AlreadyRefunded();
        if (block.timestamp >= swap.timelock) revert TimelockExpired();

        // Verify preimage
        bytes32 computedHash = sha256(abi.encodePacked(preimage));
        if (computedHash != swap.hashLock) revert InvalidPreimage();

        swap.claimed = true;

        // Transfer to participant
        if (swap.token == address(0)) {
            (bool success,) = swap.participant.call{value: swap.amount}("");
            if (!success) revert TransferFailed();
        } else {
            bool success = IERC20(swap.token).transfer(swap.participant, swap.amount);
            if (!success) revert TransferFailed();
        }

        emit SwapClaimed(swapId, swap.participant, preimage);
    }

    /// @notice Refund a swap after timelock expires
    /// @dev Only initiator can refund
    /// @param swapId Unique identifier of the swap
    function refund(bytes32 swapId) external {
        Swap storage swap = swaps[swapId];

        if (swap.initiator == address(0)) revert SwapNotExists();
        if (swap.claimed) revert AlreadyClaimed();
        if (swap.refunded) revert AlreadyRefunded();
        if (msg.sender != swap.initiator) revert NotInitiator();
        if (block.timestamp < swap.timelock) revert TimelockNotExpired();

        swap.refunded = true;

        // Transfer back to initiator
        if (swap.token == address(0)) {
            (bool success,) = swap.initiator.call{value: swap.amount}("");
            if (!success) revert TransferFailed();
        } else {
            bool success = IERC20(swap.token).transfer(swap.initiator, swap.amount);
            if (!success) revert TransferFailed();
        }

        emit SwapRefunded(swapId, swap.initiator);
    }

    /*//////////////////////////////////////////////////////////////
                            VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Get swap details
    /// @param swapId Unique identifier of the swap
    /// @return swap Swap struct with all details
    function getSwap(bytes32 swapId) external view returns (Swap memory) {
        return swaps[swapId];
    }

    /// @notice Check if a swap exists
    /// @param swapId Unique identifier of the swap
    /// @return exists True if swap exists
    function swapExists(bytes32 swapId) external view returns (bool) {
        return swaps[swapId].initiator != address(0);
    }

    /// @notice Check if a swap is active (not claimed or refunded)
    /// @param swapId Unique identifier of the swap
    /// @return active True if swap is active
    function isActive(bytes32 swapId) external view returns (bool) {
        Swap storage swap = swaps[swapId];
        return swap.initiator != address(0) && !swap.claimed && !swap.refunded;
    }

    /// @notice Check if a swap can be claimed
    /// @param swapId Unique identifier of the swap
    /// @return claimable True if swap can be claimed
    function canClaim(bytes32 swapId) external view returns (bool) {
        Swap storage swap = swaps[swapId];
        return swap.initiator != address(0) 
            && !swap.claimed 
            && !swap.refunded 
            && block.timestamp < swap.timelock;
    }

    /// @notice Check if a swap can be refunded
    /// @param swapId Unique identifier of the swap
    /// @return refundable True if swap can be refunded
    function canRefund(bytes32 swapId) external view returns (bool) {
        Swap storage swap = swaps[swapId];
        return swap.initiator != address(0) 
            && !swap.claimed 
            && !swap.refunded 
            && block.timestamp >= swap.timelock;
    }

    /// @notice Get time remaining until refund is available
    /// @param swapId Unique identifier of the swap
    /// @return remaining Seconds until timelock expires (0 if expired)
    function timeUntilRefund(bytes32 swapId) external view returns (uint256) {
        Swap storage swap = swaps[swapId];
        if (swap.timelock <= block.timestamp) return 0;
        return swap.timelock - block.timestamp;
    }

    /// @notice Compute swap ID for given parameters
    /// @dev Useful for verifying swap ID before creation
    function computeSwapId(
        address initiator,
        address participant,
        address token,
        uint256 amount,
        bytes32 hashLock,
        uint256 timelock
    ) external pure returns (bytes32) {
        return _computeSwapId(initiator, participant, token, amount, hashLock, timelock);
    }

    /// @notice Generate a hash lock from a preimage
    /// @param preimage Secret value
    /// @return hashLock SHA256 hash to use in swap creation
    function generateHashLock(bytes32 preimage) external pure returns (bytes32) {
        return sha256(abi.encodePacked(preimage));
    }

    /*//////////////////////////////////////////////////////////////
                           INTERNAL FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    function _computeSwapId(
        address initiator,
        address participant,
        address token,
        uint256 amount,
        bytes32 hashLock,
        uint256 timelock
    ) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(
            initiator,
            participant,
            token,
            amount,
            hashLock,
            timelock
        ));
    }
}

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// @title FakeNewsRegistry with paid voting, time-limited window, and rewards to majority voters
import "hardhat/console.sol";

contract FakeNewsRegistry {
    enum Verdict { Unknown, Trusted, Fake }

    struct Article {
        address submitter;
        string url;
        bytes32 contentHash;

        // voting
        uint64 submittedAt;
        uint64 votingEndsAt;
        uint256 upvotes;
        uint256 downvotes;

        // money
        uint256 pool;              // total wei paid by voters
        uint256 rewardPerWinner;   // set at finalize

        // status
        Verdict verdict;
        bool finalized;

        // per-voter data
        mapping(address => uint8) ballot; // 0=none, 1=Trusted, 2=Fake
        mapping(address => bool) claimed; // reward claimed?
    }

    uint256 public immutable voteFeeWei;        // fixed fee per vote (in wei)
    uint64  public immutable votingDuration;    // seconds

    mapping(bytes32 => Article) private articles;

    // simple non-reentrancy guard for claim
    uint256 private locked = 1;
    modifier nonReentrant() {
        require(locked == 1, "reentrancy");
        locked = 2; _;
        locked = 1;
    }

    event ArticleSubmitted(bytes32 indexed id, address indexed submitter, string url, bytes32 contentHash, uint64 votingEndsAt);
    event Voted(bytes32 indexed id, address indexed voter, bool markFake, uint256 feePaid);
    event Finalized(bytes32 indexed id, Verdict verdict, uint256 winners, uint256 pool, uint256 rewardPerWinner);
    event Claimed(bytes32 indexed id, address indexed voter, uint256 amount);

    constructor(uint256 _voteFeeWei, uint64 _votingDuration) {
        require(_voteFeeWei > 0, "fee=0");
        require(_votingDuration > 0, "dur=0");
        voteFeeWei = _voteFeeWei;
        votingDuration = _votingDuration;
    }

    function computeId(string calldata url, bytes32 contentHash) public pure returns (bytes32) {
        return keccak256(abi.encodePacked(url, contentHash));
    }

    function submit(string calldata url, bytes32 contentHash) external returns (bytes32 id) {
        id = computeId(url, contentHash);
        Article storage a = articles[id];
        require(a.submitter == address(0), "already exists");

        a.submitter = msg.sender;
        a.url = url;
        a.contentHash = contentHash;
        a.submittedAt = uint64(block.timestamp);
        a.votingEndsAt = uint64(block.timestamp) + votingDuration;
        a.verdict = Verdict.Unknown;

        emit ArticleSubmitted(id, msg.sender, url, contentHash, a.votingEndsAt);
    }

    /// @notice Pay exactly voteFeeWei to cast one vote during the window.
    ///         markFake=false == upvote Trusted; markFake=true == vote Fake
    function vote(bytes32 id, bool markFake) external payable {
        Article storage a = articles[id];
        require(a.submitter != address(0), "not found");
        require(block.timestamp < a.votingEndsAt, "voting closed");
        require(msg.value == voteFeeWei, "bad fee");
        require(a.ballot[msg.sender] == 0, "already voted");

        a.ballot[msg.sender] = markFake ? 2 : 1;
        if (markFake) a.downvotes++; else a.upvotes++;
        a.pool += msg.value;

        emit Voted(id, msg.sender, markFake, msg.value);
    }

    /// @notice Anyone can finalize after voting window. Tie => Trusted (same as before).
    function finalize(bytes32 id) external {
        Article storage a = articles[id];
        require(a.submitter != address(0), "not found");
        require(!a.finalized, "already finalized");
        require(block.timestamp >= a.votingEndsAt, "too early");

        if (a.upvotes >= a.downvotes) {
            a.verdict = Verdict.Trusted;
            uint256 winners = a.upvotes;
            a.rewardPerWinner = (winners > 0) ? a.pool / winners : 0;
            a.finalized = true;
            emit Finalized(id, a.verdict, winners, a.pool, a.rewardPerWinner);
        } else {
            a.verdict = Verdict.Fake;
            uint256 winners = a.downvotes;
            a.rewardPerWinner = (winners > 0) ? a.pool / winners : 0;
            a.finalized = true;
            emit Finalized(id, a.verdict, winners, a.pool, a.rewardPerWinner);
        }
    }

    /// @notice Winner claims a fixed share; losers and non-voters cannot claim.
    function claim(bytes32 id) external nonReentrant {
        Article storage a = articles[id];
        require(a.finalized, "not finalized");

        uint8 b = a.ballot[msg.sender];
        require(b != 0, "did not vote");

        bool isWinner = (a.verdict == Verdict.Trusted && b == 1) || (a.verdict == Verdict.Fake && b == 2);
        require(isWinner, "not in majority");
        require(!a.claimed[msg.sender], "already claimed");

        a.claimed[msg.sender] = true;
        uint256 amount = a.rewardPerWinner;
        (bool ok, ) = msg.sender.call{value: amount}("");
        require(ok, "transfer failed");
        console.log("Amount claimed : ", amount);
        emit Claimed(id, msg.sender, amount);
    }

    /// @notice View helper
    function get(bytes32 id) external view returns (
        address submitter,
        string memory url,
        bytes32 contentHash,
        uint256 upvotes,
        uint256 downvotes,
        Verdict verdict,
        bool finalized,
        uint64 submittedAt,
        uint64 votingEndsAt,
        uint256 pool,
        uint256 rewardPerWinner
    ) {
        Article storage a = articles[id];
        require(a.submitter != address(0), "not found");
        return (
            a.submitter, a.url, a.contentHash,
            a.upvotes, a.downvotes,
            a.verdict, a.finalized,
            a.submittedAt, a.votingEndsAt,
            a.pool, a.rewardPerWinner
        );
    }

    /// @notice Quick check for UI
    function hasVoted(bytes32 id, address user) external view returns (bool) {
        Article storage a = articles[id];
        require(a.submitter != address(0), "not found");
        return a.ballot[user] != 0;
    }
}

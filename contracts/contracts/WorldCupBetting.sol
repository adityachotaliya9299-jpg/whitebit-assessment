// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface IReputationSystem {
    function updateReputation(address user, bool correct) external;
    function getReputation(address user) external view returns (uint256);
}



/**
 * @title WorldCupBetting
 * @author Aditya Chotaliya <adityachotaliya.vercel.app>
 * 
 */

contract WorldCupBetting is ReentrancyGuard, Ownable {






    
    //enum
    enum MarketStatus {
        Open,       
        Closed,     
        Resolved,     
        Cancelled   
    }
    struct Market {
        uint256      id;
        string       title;
        string       description;
        string[]     outcomes;
        uint256      resolutionTime;
        address      arbitrator;
        address      tokenAddress;
        MarketStatus status;
        uint256      resolvedOutcome;
        address      creator;
    }
    struct Bet {
        uint256 id;
        uint256 marketId;
        address owner;
        uint256 outcome;
        uint256 amount;
        bool    claimed;
        bool    listed;
        uint256 listPrice;
    }

    //State
    IReputationSystem public reputationSystem;
    uint256 public marketCount;
    uint256 public betCount;
    mapping(uint256 => Market)  private _markets;
    mapping(uint256 => Bet)     private _bets;
    mapping(uint256 => uint256[]) private _marketBets;
    mapping(address => uint256[]) private _userBets;

    mapping(uint256 => mapping(uint256 => uint256)) public marketOutcomeTotals;

    mapping(address => uint256) private _fees;

    //Constructor
    constructor(address _reputationSystem) Ownable(msg.sender) {
        reputationSystem = IReputationSystem(_reputationSystem);
    }

    //Core 
    function createMarket(
        string memory   title,
        string memory   description,
        string[] memory outcomes,
        uint256         resolutionTime,
        address         arbitrator,
        address         tokenAddress
    ) external returns (uint256 marketId) {
        marketCount++;
        marketId = marketCount;

        Market storage m = _markets[marketId];
        m.id             = marketId;
        m.title          = title;
        m.description    = description;
        m.outcomes       = outcomes;
        m.resolutionTime = resolutionTime;
        m.arbitrator     = arbitrator;
        m.tokenAddress   = tokenAddress;
        m.status         = MarketStatus.Open;
        m.creator        = msg.sender;
    }

    function placeBet(
        uint256 marketId,
        uint256 outcome,
        uint256 amount,
        uint256 minShares
    ) external payable nonReentrant returns (uint256 betId) {
        Market storage m = _markets[marketId];
        require(block.timestamp < m.resolutionTime, "Market closed");
        require(m.status == MarketStatus.Open,      "Market closed");
        require(outcome < m.outcomes.length,        "Invalid outcome");
        uint256 deposited;
        if (m.tokenAddress == address(0)) {
            deposited = msg.value;
        } else {
            deposited = amount;
            require(
                IERC20(m.tokenAddress).transferFrom(msg.sender, address(this), deposited),
                "Token transfer failed"
            );
        }

        require(deposited >= minShares, "Slippage exceeded");

        betCount++;
        betId = betCount;

        _bets[betId] = Bet({
            id:        betId,
            marketId:  marketId,
            owner:     msg.sender,
            outcome:   outcome,
            amount:    deposited,
            claimed:   false,
            listed:    false,
            listPrice: 0
        });

        _marketBets[marketId].push(betId);
        _userBets[msg.sender].push(betId);
        marketOutcomeTotals[marketId][outcome] += deposited;
    }

    function resolveMarket(uint256 marketId, uint256 outcome) external {
        Market storage m = _markets[marketId];

        require(block.timestamp >= m.resolutionTime, "Too early");
        require(msg.sender == m.arbitrator,          "Only arbitrator");
        require(
            m.status == MarketStatus.Open || m.status == MarketStatus.Closed,
            "Already resolved"
        );
        require(outcome < m.outcomes.length, "Invalid outcome");

        m.status          = MarketStatus.Resolved;
        m.resolvedOutcome = outcome;
    }

    function claimWinnings(uint256 betId) external nonReentrant {
        Bet storage    bet = _bets[betId];
        Market storage m   = _markets[bet.marketId];

        require(m.status == MarketStatus.Resolved, "Not resolved");
        require(bet.owner == msg.sender,            "Not your bet");
        require(!bet.claimed,                       "Already claimed");

        bet.claimed = true;
        bool won = (bet.outcome == m.resolvedOutcome);
       if (won) {
            uint256 totalPool;
            for (uint256 i = 0; i < m.outcomes.length; i++) {
                totalPool += marketOutcomeTotals[bet.marketId][i];
            }
            uint256 winnerPool  = marketOutcomeTotals[bet.marketId][m.resolvedOutcome];
            uint256 grossPayout = (bet.amount * totalPool) / winnerPool;
            uint256 fee         = (grossPayout * 2) / 100;
            uint256 netPayout   = grossPayout - fee;
            _fees[m.tokenAddress] += fee;
            _transfer(m.tokenAddress, msg.sender, netPayout);
        }
        try reputationSystem.updateReputation(msg.sender, won) {} catch {}
    }
    function listPosition(uint256 betId, uint256 price) external {
        Bet storage    bet = _bets[betId];
        Market storage m   = _markets[bet.marketId];

        require(bet.owner == msg.sender,        "Not your bet");
        require(!bet.listed,                    "Already listed");
        require(!bet.claimed,                   "Already claimed");
        require(m.status == MarketStatus.Open,  "Market not open");

        bet.listed    = true;
        bet.listPrice = price;
    }

    function cancelListing(uint256 betId) external {
        Bet storage bet = _bets[betId];

        require(bet.owner == msg.sender, "Not your bet");
        require(bet.listed,              "Not listed");

        bet.listed    = false;
        bet.listPrice = 0;
    }

    function buyPosition(uint256 betId) external payable nonReentrant {
        Bet storage    bet = _bets[betId];
        Market storage m   = _markets[bet.marketId];

        require(bet.listed,              "Not listed");
        require(msg.sender != bet.owner, "Cannot buy own position");

        address seller = bet.owner;
        uint256 price  = bet.listPrice;

        bet.listed    = false;
        bet.listPrice = 0;
        bet.owner     = msg.sender;

        _userBets[msg.sender].push(betId);

        if (m.tokenAddress == address(0)) {
            require(msg.value >= price, "Insufficient ETH");
            (bool ok,) = seller.call{value: price}("");
            require(ok, "ETH transfer failed");
            if (msg.value > price) {
                (bool refund,) = msg.sender.call{value: msg.value - price}("");
                require(refund, "Refund failed");
            }
        } else {
            require(
                IERC20(m.tokenAddress).transferFrom(msg.sender, seller, price),
                "Token transfer failed"
            );
        }
    }
    //fees
    function withdrawFees(address tokenAddress) external onlyOwner nonReentrant {
        uint256 amount = _fees[tokenAddress];
        require(amount > 0, "No fees");
        _fees[tokenAddress] = 0;
        _transfer(tokenAddress, owner(), amount);
    }

    function getAvailableFees(address tokenAddress) external view returns (uint256) {
        return _fees[tokenAddress];
    }

    // view
    function calculateShares(
        uint256,
        uint256,
        uint256 amount
    ) public pure returns (uint256) {
        return amount;
    }
    function getPrice(uint256 marketId, uint256 outcome) public view returns (uint256) {
        Market storage m = _markets[marketId];
        uint256 total;
        for (uint256 i = 0; i < m.outcomes.length; i++) {
            total += marketOutcomeTotals[marketId][i];
        }
        if (total == 0) return 0;
        return (marketOutcomeTotals[marketId][outcome] * 1e18) / total;
    }
    function getTotalPool(uint256 marketId) public view returns (uint256) {
        Market storage m = _markets[marketId];
        uint256 total;
        for (uint256 i = 0; i < m.outcomes.length; i++) {
            total += marketOutcomeTotals[marketId][i];
        }
        return total;
    }

    function getUserBets(address user) external view returns (uint256[] memory) {
        return _userBets[user];
    }

    function getMarketBets(uint256 marketId) external view returns (uint256[] memory) {
        return _marketBets[marketId];
    }

    function getMarket(uint256 marketId)
        external
        view
        returns (
            uint256         id,
            string memory   title,
            string memory   description,
            string[] memory outcomes,
            uint256         resolutionTime,
            address         arbitrator,
            address         tokenAddress,
            MarketStatus    status,
            uint256         resolvedOutcome,
            address         creator
        )
    {
        Market storage m = _markets[marketId];
        return (
            m.id,
            m.title,
            m.description,
            m.outcomes,
            m.resolutionTime,
            m.arbitrator,
            m.tokenAddress,
            m.status,
            m.resolvedOutcome,
            m.creator
        );
    }

    //internal

    function _transfer(address token, address to, uint256 amount) internal {
        if (token == address(0)) {
            (bool ok,) = to.call{value: amount}("");
            require(ok, "ETH transfer failed");
        } else {
            require(IERC20(token).transfer(to, amount), "Token transfer failed");
        }
    }

    receive() external payable {}
}

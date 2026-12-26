-- AICompanion: use Starbound's vanilla pathfinding action to approach an assigned tile.
-- The companion mining state and public wrappers are provided by companion.lua.

local function miningNavLog(message)
  if sb and type(sb.logInfo) == "function" then
    sb.logInfo("[AICompanion][MiningNavigation] " .. tostring(message))
  end
end

function companionMiningMoveToTarget(args, board, node)
  if type(companionIsMiningActive) ~= "function" or
     type(companionGetMiningApproach) ~= "function" then
    miningNavLog("ERROR | mining API wrappers are unavailable")
    return false
  end

  if not companionIsMiningActive() then
    return false
  end

  if type(moveToPosition) ~= "function" then
    miningNavLog("ERROR | vanilla moveToPosition is unavailable")
    return false
  end

  -- A failed route is retried only after companion_mining.lua's cooldown.
  if type(companionMiningPathRetryRemaining) == "function" then
    while companionIsMiningActive() and companionMiningPathRetryRemaining() > 0 do
      coroutine.yield()
    end
  end
  if not companionIsMiningActive() then
    return false
  end

  local approach = companionGetMiningApproach()
  if type(approach) ~= "table" or
     type(approach[1]) ~= "number" or
     type(approach[2]) ~= "number" then
    miningNavLog("ERROR | no valid approach position")
    return false
  end

  miningNavLog("PATH START | target approach=" ..
    tostring(approach[1]) .. "," .. tostring(approach[2]))

  -- moveToPosition is Starbound's own A*/platformer pathfinding action.
  -- Leave pathOptions at vanilla defaults (70000 nodes / default costs),
  -- and let groundPosition find a safe standing point beside/above the tile.
  local moved = moveToPosition({
    position = approach,
    run = false,
    groundPosition = true,
    minGround = -4,
    maxGround = 4,
    avoidLiquid = true
  }, board, node)

  local inReach, targetDistance = false, nil
  if type(companionMiningIsInReach) == "function" then
    inReach, targetDistance = companionMiningIsInReach()
  end

  if moved == false or not inReach then
    miningNavLog("PATH FAILED | moveResult=" .. tostring(moved) ..
      " | targetDistance=" .. tostring(targetDistance) ..
      " | reachCheck=" .. tostring(inReach))
    if companionIsMiningActive() and
       type(companionMiningPathFailed) == "function" then
      companionMiningPathFailed()
    end
    return false
  end

  miningNavLog("PATH ARRIVED | targetDistance=" .. string.format("%.2f", targetDistance))
  return moved
end

function companionMiningWaitForCompletion(args, board, node)
  if type(companionIsMiningActive) ~= "function" then
    return false
  end

  while companionIsMiningActive() do
    local status = type(companionGetMiningStatus) == "function" and
      companionGetMiningStatus() or nil
    if status and status.reason == "out of reach" then
      companionMiningMoveToTarget(args, board, node)
    end
    coroutine.yield()
  end

  return true
end

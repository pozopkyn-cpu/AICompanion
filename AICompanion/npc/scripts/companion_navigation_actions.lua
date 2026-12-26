-- Behavior-tree action for AI-driven navigation.
-- moveToPosition is Starbound's native A*/platformer navigation routine.

local function navigationLog(message)
  if type(sb) == "table" and type(sb.logInfo) == "function" then
    sb.logInfo("[AICompanion][NavigationBehavior] " .. tostring(message))
  end
end

function companionNavigationMoveToTarget(args, board, node)
  local navigation = CompanionNavigation
  if type(navigation) ~= "table" or type(navigation.getRequest) ~= "function" then
    navigationLog("ERROR | navigation module unavailable")
    return false
  end
  if type(moveToPosition) ~= "function" then
    navigationLog("ERROR | vanilla moveToPosition unavailable")
    return false
  end

  local request = navigation.getRequest()
  if not request then return false end
  if request.cancelRequested then
    navigation.finish(request.id, false, "cancelled_before_path_start")
    return false
  end
  if not navigation.markRunning(request.id) then return false end

  navigationLog("PATH START | id=" .. request.id ..
    " | target=" .. tostring(request.position[1]) .. "," .. tostring(request.position[2]))

  local moved = moveToPosition({
    position = request.position,
    run = false,
    groundPosition = true,
    minGround = -4,
    maxGround = 4,
    avoidLiquid = true
  }, board, node)

  local latest = navigation.getRequest()
  if latest and latest.id == request.id then
    if latest.cancelRequested then
      navigation.finish(request.id, false, "cancelled_after_path")
    elseif moved == false then
      navigation.finish(request.id, false, "pathfinding_failed")
    else
      navigation.finish(request.id, true, "arrived")
    end
  end
  return moved ~= false
end

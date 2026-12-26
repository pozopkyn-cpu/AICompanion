-- AICompanion action adapters v0.5.1
-- Connects only to existing, verified routines. It does not fake movement or combat.

local Actions = {}
local brain = nil
local navigation = nil
local taskRuntime = CompanionTaskRuntime
local activeCollectItem = nil
local activeResourceTask = nil
local installed = false
local speechCooldown = 0
local speechWrapper = nil
local previousPickupUpdate = nil
local pickupWrapped = false
local SPEECH_COOLDOWN = 25.0
local lastExploreDirection = 1

local function logInfo(message)
  if type(sb) == "table" and type(sb.logInfo) == "function" then
    sb.logInfo("[AICompanion][Actions] " .. tostring(message))
  end
end

local function safeWorldCall(methodName, ...)
  if type(world) ~= "table" or type(world[methodName]) ~= "function" then
    return nil
  end
  local ok, result = pcall(world[methodName], ...)
  if ok then return result end
  return nil
end

local function addDescriptorCount(counts, descriptor)
  local name, amount
  if type(descriptor) == "string" then
    name, amount = descriptor, 1
  elseif type(descriptor) == "table" then
    name = descriptor.name
    amount = tonumber(descriptor.count) or 1
  end
  if type(name) == "string" and name ~= "" then
    counts[name] = (counts[name] or 0) + math.max(1, amount)
  end
end

-- Counts inventory plus currently equipped slots so automatic equipment swaps
-- are still recognized as successful item acquisition.
local function snapshotOwnedItems()
  local counts = {}
  if type(storage) == "table" and type(storage.companionInventory) == "table" then
    local slots = storage.companionInventory.slots
    if type(slots) == "table" then
      for _, descriptor in ipairs(slots) do
        addDescriptorCount(counts, descriptor)
      end
    end
  end

  if type(self) == "table" then
    local equipment = {
      self.primary, self.alt, self.sheathedPrimary, self.sheathedAlt,
      self.head, self.chest, self.legs, self.back,
      self.headCosmetic, self.chestCosmetic, self.legsCosmetic, self.backCosmetic
    }
    for _, descriptor in pairs(equipment) do
      addDescriptorCount(counts, descriptor)
    end
  end
  return counts
end

local function installPickupLearningHook()
  if pickupWrapped or type(companionPickupUpdate) ~= "function" then
    return pickupWrapped
  end

  previousPickupUpdate = companionPickupUpdate
  companionPickupUpdate = function(dt)
    local before = snapshotOwnedItems()
    local result = previousPickupUpdate(dt)
    local after = snapshotOwnedItems()

    if brain and type(brain.reportEvent) == "function" then
      for itemName, amountAfter in pairs(after) do
        local gained = amountAfter - (before[itemName] or 0)
        if gained > 0 then
          brain.reportEvent("item_picked_up", {
            itemName = itemName,
            amount = gained
          }, 1, 0.5)
          logInfo("ITEM ACQUIRED | " .. itemName .. " | amount=" .. tostring(gained))
        end
      end
    end
    return result
  end

  pickupWrapped = true
  return true
end

local function installSpeechCooldown()
  if type(companionAutonomousSpeech) ~= "function" then
    pcall(require, "/npc/scripts/companion_ai.lua")
  end
  if type(companionAutonomousSpeech) ~= "function" then
    return false
  end
  if companionAutonomousSpeech == speechWrapper then
    return true
  end

  local originalSpeech = companionAutonomousSpeech
  speechWrapper = function(...)
    if speechCooldown > 0 then
      return false, "speech_cooldown"
    end
    speechCooldown = SPEECH_COOLDOWN
    local ok, accepted, detail = pcall(originalSpeech, ...)
    if not ok then
      speechCooldown = 0
      error(accepted)
    end
    if accepted == false then
      speechCooldown = 0
      return false, detail or "speech_not_dispatched"
    end
    return true, detail or accepted
  end
  companionAutonomousSpeech = speechWrapper
  return true
end

local function startSocialize(decision, context)
  context = type(context) == "table" and context or {}
  if context.playerVisible ~= true then
    return false, "player_not_visible"
  end
  local distance = tonumber(context.playerDistance)
  if not distance or distance > 12 then
    return false, "player_outside_dialogue_range"
  end
  if speechCooldown > 0 then
    return false, "speech_cooldown"
  end
  if not installSpeechCooldown() then
    return false, "companionAutonomousSpeech_unavailable"
  end

  local ok, called, detail = pcall(companionAutonomousSpeech)
  if not ok then return false, tostring(called) end
  if called == false then return false, tostring(detail or "speech_not_dispatched") end

  if brain and type(brain.completeGoal) == "function" then
    brain.completeGoal(true, "legacy_dialogue_routine_invoked", {
      playerIdentity = context.playerIdentity,
      playerName = context.playerName
    })
  end
  logInfo("SOCIALIZE DISPATCHED | player=" .. tostring(context.playerName or context.playerIdentity))
  return true, "legacy_dialogue_routine_invoked"
end

local function performPickupConfirmation(item, beforeCounts)
  if type(companionPickupUpdate) ~= "function" then
    return false, "legacy_pickup_routine_unavailable"
  end

  local after = snapshotOwnedItems()
  local gained = (after[item.name] or 0) - ((beforeCounts and beforeCounts[item.name]) or 0)
  if gained > 0 then return true, gained end

  if item.entityId ~= nil then
    local stillExists = safeWorldCall("entityExists", item.entityId)
    if stillExists == false then
      return false, "drop_disappeared_without_inventory_confirmation"
    end
  end

  local oldTimer = type(self) == "table" and self.companionPickupTimer or nil
  if type(self) == "table" then self.companionPickupTimer = 0 end
  local ok, err = pcall(companionPickupUpdate, 0)
  if type(self) == "table" then self.companionPickupTimer = oldTimer end
  if not ok then return false, tostring(err) end

  after = snapshotOwnedItems()
  gained = (after[item.name] or 0) - ((beforeCounts and beforeCounts[item.name]) or 0)
  if gained <= 0 then
    return false, "legacy_pickup_did_not_confirm_item"
  end
  return true, gained
end

local function finishApproachedCollection()
  local pending = activeCollectItem
  if not pending or type(navigation) ~= "table"
    or type(navigation.getLastResult) ~= "function" then return end

  local result = navigation.getLastResult()
  if type(result) ~= "table" or result.id ~= pending.requestId then return end

  if result.status == "completed" then
    local confirmed, amountOrReason = performPickupConfirmation(pending.item, pending.beforeCounts)
    local details = {
      itemName = pending.item.name,
      dropEntityId = pending.item.entityId,
      navigationId = pending.requestId
    }
    if confirmed then
      details.amount = amountOrReason
      if taskRuntime and type(taskRuntime.complete) == "function" then
        taskRuntime.complete(details)
      end
      if brain and type(brain.completeGoal) == "function" then
        brain.completeGoal(true, "item_collected_after_approach", details)
      end
      logInfo("COLLECT ITEM COMPLETE | item=" .. pending.item.name ..
        " | amount=" .. tostring(amountOrReason) .. " | via=approach")
    else
      details.reason = tostring(amountOrReason)
      if taskRuntime and type(taskRuntime.fail) == "function" then
        taskRuntime.fail(amountOrReason, details)
      end
      if brain and type(brain.completeGoal) == "function" then
        brain.completeGoal(false, amountOrReason, details)
      end
      logInfo("COLLECT ITEM FAILED | item=" .. pending.item.name ..
        " | reason=" .. tostring(amountOrReason))
    end
  end

  -- Failed paths are already failed by Navigation; cancelled paths are paused.
  -- In both cases Brain has already handled or interrupted the goal.
  activeCollectItem = nil
end

local function startCollectItem(decision, context)
  context = type(context) == "table" and context or {}
  local item = context.nearbyItem
  if type(item) ~= "table" or type(item.name) ~= "string" then
    return false, "no_nearby_item_descriptor"
  end
  if activeCollectItem then return false, "collection_already_active" end

  local distance = tonumber(item.distance)
  if not distance then return false, "item_distance_unavailable" end
  if item.entityId ~= nil then
    local stillExists = safeWorldCall("entityExists", item.entityId)
    if stillExists == false then return false, "stale_item_observation" end
  end

  local beforeCounts = snapshotOwnedItems()
  if distance <= 3.0 then
    local confirmed, amountOrReason = performPickupConfirmation(item, beforeCounts)
    if not confirmed then return false, tostring(amountOrReason) end
    if brain and type(brain.completeGoal) == "function" then
      brain.completeGoal(true, "item_collected", {
        itemName = item.name,
        amount = amountOrReason,
        dropEntityId = item.entityId
      })
    end
    logInfo("COLLECT ITEM COMPLETE | item=" .. item.name ..
      " | amount=" .. tostring(amountOrReason) .. " | via=nearby")
    return true, "legacy_pickup_confirmed"
  end

  if distance > 8.0 then return false, "item_outside_approach_radius" end
  if type(navigation) ~= "table" or type(navigation.begin) ~= "function" then
    return false, "navigation_module_unavailable"
  end

  local selfPosition = context.sensorSelfPosition
  local itemPosition = item.position
  if type(itemPosition) ~= "table" and item.entityId ~= nil then
    itemPosition = safeWorldCall("entityPosition", item.entityId)
  end
  if type(selfPosition) ~= "table" or type(itemPosition) ~= "table"
    or type(selfPosition[1]) ~= "number" or type(selfPosition[2]) ~= "number"
    or type(itemPosition[1]) ~= "number" or type(itemPosition[2]) ~= "number" then
    return false, "item_approach_position_unavailable"
  end

  -- Stop just beside the drop so the legacy three-tile pickup routine can
  -- confirm acquisition after the path behavior reports arrival.
  local dx = itemPosition[1] - selfPosition[1]
  local dy = itemPosition[2] - selfPosition[2]
  local magnitude = math.sqrt(dx * dx + dy * dy)
  if magnitude <= 0 then return false, "invalid_item_approach_vector" end
  local approachDistance = 1.25
  local target = {
    itemPosition[1] - (dx / magnitude) * approachDistance,
    itemPosition[2] - (dy / magnitude) * approachDistance
  }
  local metadata = {
    deferCompletion = true,
    itemName = item.name,
    itemEntityId = item.entityId,
    itemCount = tonumber(item.count) or 1
  }
  local accepted, requestId = navigation.begin("collect_item", target, metadata)
  if not accepted then return false, requestId end

  activeCollectItem = {
    requestId = requestId,
    item = {
      name = item.name,
      entityId = item.entityId,
      count = tonumber(item.count) or 1,
      position = { itemPosition[1], itemPosition[2] }
    },
    beforeCounts = beforeCounts
  }
  logInfo("COLLECT ITEM APPROACH | item=" .. item.name ..
    " | distance=" .. string.format("%.2f", distance) ..
    " | request=" .. tostring(requestId))
  return true, "approach_queued:" .. tostring(requestId)
end

local function startGatherResource(decision, context)
  context = type(context) == "table" and context or {}
  local resource = context.nearbyResource
  local mining = CompanionMining
  if context.manualActionActive == true then return false, "manual_action_active" end
  if activeResourceTask then return false, "resource_task_already_active" end
  if type(resource) ~= "table" or type(resource.position) ~= "table"
    or type(resource.material) ~= "string" then
    return false, "no_safe_resource_target"
  end
  if type(mining) ~= "table" or type(mining.setTarget) ~= "function"
    or type(mining.canMine) ~= "function" then
    return false, "mining_adapter_unavailable"
  end
  if mining.canMine() ~= true then return false, "no_usable_mining_tool" end

  local position = { math.floor(resource.position[1]), math.floor(resource.position[2]) }
  local layer = resource.layer or "foreground"
  local currentMaterial = safeWorldCall("material", position, layer)
  if currentMaterial ~= resource.material then return false, "resource_changed" end
  if type(CompanionResourcePlanner) ~= "table"
    or CompanionResourcePlanner.isAllowedMaterial(currentMaterial) ~= true then
    return false, "material_not_on_safe_ore_whitelist"
  end
  if safeWorldCall("isTileProtected", position) == true then
    return false, "resource_tile_protected"
  end

  local taskId = nil
  if type(taskRuntime) == "table" and type(taskRuntime.getActive) == "function" then
    local previous = taskRuntime.getActive()
    if type(previous) == "table" and previous.status == "paused"
      and previous.kind == "gather_resource" and type(previous.target) == "table"
      and type(previous.target.position) == "table"
      and previous.target.position[1] == position[1]
      and previous.target.position[2] == position[2] then
      local resumed, id = taskRuntime.resume(previous.id)
      if resumed then taskId = id end
    end
  end
  if not taskId and type(taskRuntime) == "table" and type(taskRuntime.begin) == "function" then
    local created, id = taskRuntime.begin("gather_resource",
      { position = position, layer = layer, material = currentMaterial },
      { source = "autonomous_brain", bounded = true })
    if not created then return false, id end
    taskId = id
  end

  local accepted, reason = mining.setTarget(position, layer, "autonomous")
  if not accepted then
    if taskRuntime and taskId and type(taskRuntime.fail) == "function" then
      taskRuntime.fail(reason or "mining_target_rejected")
    end
    return false, reason or "mining_target_rejected"
  end

  activeResourceTask = {
    taskId = taskId,
    position = position,
    layer = layer,
    material = currentMaterial,
    elapsed = 0
  }
  logInfo("GATHER RESOURCE START | material=" .. currentMaterial ..
    " | position=" .. tostring(position[1]) .. "," .. tostring(position[2]) ..
    " | task=" .. tostring(taskId or "untracked"))
  return true, "ore_target_assigned"
end

local function cancelResourceTask(decision, context, reason)
  if not activeResourceTask then return false, "no_autonomous_resource_task" end
  local pending = activeResourceTask
  if type(CompanionMining) == "table" and type(CompanionMining.clearTarget) == "function" then
    CompanionMining.clearTarget(reason or "autonomous_goal_interrupted")
  end
  if taskRuntime and pending.taskId and type(taskRuntime.pause) == "function" then
    taskRuntime.pause(pending.taskId, reason or "autonomous_goal_interrupted")
  end
  activeResourceTask = nil
  logInfo("GATHER RESOURCE PAUSED | material=" .. pending.material ..
    " | reason=" .. tostring(reason or "interrupted"))
  return true, "resource_task_paused"
end

local function finishAutonomousResourceTask(dt)
  local pending = activeResourceTask
  if not pending then return end
  pending.elapsed = pending.elapsed + math.max(0, tonumber(dt) or 0)
  local mining = CompanionMining
  local status = type(mining) == "table" and type(mining.getStatus) == "function"
    and mining.getStatus() or nil
  if type(status) == "table" and status.active == true then
    local stage = status.reason == "working" and "mining" or "approaching"
    if pending.lastStage ~= stage then
      pending.lastStage = stage
      if taskRuntime and pending.taskId and type(taskRuntime.progress) == "function" then
        taskRuntime.progress(pending.taskId, stage, stage == "mining" and 0.65 or 0.15, {
          material = pending.material,
          position = pending.position
        })
      end
    end
    if status.reason == "no mining tool" then
      mining.clearTarget("no_usable_mining_tool")
      status = mining.getStatus()
    elseif pending.elapsed > 90 then
      mining.clearTarget("autonomous_mining_timeout")
      status = mining.getStatus()
    else
      return
    end
  end

  local reason = type(status) == "table" and status.reason or "mining_stopped_without_result"
  local details = {
    material = pending.material,
    position = pending.position,
    layer = pending.layer,
    taskId = pending.taskId
  }
  if reason == "tile mined" then
    if type(CompanionResourcePlanner) == "table"
      and type(CompanionResourcePlanner.clearFailure) == "function" then
      CompanionResourcePlanner.clearFailure(pending.position)
    end
    if taskRuntime and pending.taskId and type(taskRuntime.complete) == "function" then
      taskRuntime.complete(details)
    end
    if brain and type(brain.completeGoal) == "function" then
      brain.completeGoal(true, "ore_tile_mined", {
        material = pending.material,
        position = pending.position,
        learningEvent = "task_completed"
      })
    end
    logInfo("GATHER RESOURCE COMPLETE | material=" .. pending.material)
  else
    details.reason = tostring(reason)
    if type(CompanionResourcePlanner) == "table"
      and type(CompanionResourcePlanner.markFailed) == "function" then
      CompanionResourcePlanner.markFailed(pending.position, reason, 30)
    end
    if taskRuntime and pending.taskId and type(taskRuntime.fail) == "function" then
      taskRuntime.fail(reason, details)
    end
    if brain and type(brain.completeGoal) == "function" then
      brain.completeGoal(false, reason, details)
    end
    logInfo("GATHER RESOURCE FAILED | material=" .. pending.material ..
      " | reason=" .. tostring(reason))
  end
  activeResourceTask = nil
end

local function startNavigation(decision, context)
  context = type(context) == "table" and context or {}
  if type(navigation) ~= "table" or type(navigation.begin) ~= "function" then
    return false, "navigation_module_unavailable"
  end

  local intent = decision and decision.intent
  local selfPosition = context.sensorSelfPosition
  local target = nil

  local metadata = {
    playerIdentity = context.playerIdentity,
    playerName = context.playerName
  }
  if intent == "explore" then
    if type(selfPosition) ~= "table" then return false, "companion_position_unavailable" end
    -- Alternate direction to reduce immediate back-and-forth oscillation.
    -- This is a bounded excursion, never a player-follow target.
    lastExploreDirection = -lastExploreDirection
    local distance = math.random(7, 11)
    target = {
      selfPosition[1] + lastExploreDirection * distance,
      selfPosition[2]
    }
  elseif intent == "investigate" then
    local point = context.pointOfInterestData
    if type(point) ~= "table" or type(point.position) ~= "table" then
      return false, "point_of_interest_unavailable"
    end
    target = { point.position[1], point.position[2] }
    metadata.pointOfInterestKey = point.key
    metadata.pointOfInterestName = point.name
    metadata.pointOfInterestId = point.entityId
  else
    return false, "unsupported_navigation_intent"
  end

  local accepted, requestId = navigation.begin(intent, target, metadata)
  if not accepted then return false, requestId end
  logInfo("NAVIGATION DISPATCHED | intent=" .. tostring(intent) ..
    " | request=" .. tostring(requestId))
  return true, "navigation_queued:" .. tostring(requestId)
end

local function cancelNavigation(decision, context, reason)
  if type(navigation) ~= "table" or type(navigation.cancel) ~= "function" then
    return false, "navigation_module_unavailable"
  end
  return navigation.cancel(reason or "brain_goal_interrupted")
end

function Actions.install(brainModule)
  brain = brainModule or CompanionBrain
  navigation = CompanionNavigation
  if not brain or type(brain.registerAction) ~= "function" then
    return false
  end

  installPickupLearningHook()
  installSpeechCooldown()
  brain.registerAction("socialize", startSocialize)
  brain.registerAction("collect_item", startCollectItem, cancelNavigation)
  brain.registerAction("gather_resource", startGatherResource, cancelResourceTask)
  brain.registerAction("explore", startNavigation, cancelNavigation)
  brain.registerAction("investigate", startNavigation, cancelNavigation)

  if not installed then
    installed = true
    logInfo("READY | connected=socialize,collect_item,gather_resource,explore,investigate | legacy=dialogue,pickup | mining=ore_whitelist | combat=vanilla_hostiletracking+npccombat+tactical_equipment")
  end
  return true
end

function Actions.update(dt)
  local step = math.max(0, tonumber(dt) or 0)
  speechCooldown = math.max(0, speechCooldown - step)
  if type(CompanionResourcePlanner) == "table"
    and type(CompanionResourcePlanner.update) == "function" then
    CompanionResourcePlanner.update(step)
  end
  if type(navigation) == "table" and type(navigation.update) == "function" then
    navigation.update(step)
  end
  finishApproachedCollection()
  finishAutonomousResourceTask(step)
  -- The installed pickup routine remains responsible for its own cadence.
end

Actions.version = "0.5.1"
CompanionAIActions = Actions
return Actions

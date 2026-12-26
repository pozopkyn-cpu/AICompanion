-- AICompanion action adapters v0.2.3
-- Connects only to existing, verified routines. It does not fake movement or combat.

local Actions = {}
local brain = nil
local navigation = nil
local installed = false
local speechCooldown = 0
local speechWrapper = nil
local previousPickupUpdate = nil
local pickupWrapped = false
-- Keep a stable side of the player so a tiny position change cannot make the
-- follow target jump from one side to the other on successive decisions.
local followSideByIdentity = {}

local SPEECH_COOLDOWN = 25.0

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
    local ok, result = pcall(originalSpeech, ...)
    if not ok then
      speechCooldown = 0
      error(result)
    end
    return true, result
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

local function startCollectItem(decision, context)
  context = type(context) == "table" and context or {}
  local item = context.nearbyItem
  if type(item) ~= "table" or type(item.name) ~= "string" then
    return false, "no_nearby_item_descriptor"
  end

  local distance = tonumber(item.distance)
  if not distance or distance > 3.0 then
    return false, "item_outside_legacy_pickup_radius"
  end
  if type(companionPickupUpdate) ~= "function" then
    return false, "legacy_pickup_routine_unavailable"
  end

  if item.entityId ~= nil then
    local stillExists = safeWorldCall("entityExists", item.entityId)
    if stillExists == false then
      return false, "stale_item_observation"
    end
  end

  local before = snapshotOwnedItems()
  local oldTimer = type(self) == "table" and self.companionPickupTimer or nil
  if type(self) == "table" then self.companionPickupTimer = 0 end

  local ok, err = pcall(companionPickupUpdate, 0)
  if not ok then
    if type(self) == "table" then self.companionPickupTimer = oldTimer end
    return false, tostring(err)
  end

  local after = snapshotOwnedItems()
  local gained = (after[item.name] or 0) - (before[item.name] or 0)
  if gained <= 0 then
    local exists = item.entityId ~= nil and safeWorldCall("entityExists", item.entityId)
    return false, exists == false and "drop_disappeared_without_inventory_confirmation"
      or "legacy_pickup_did_not_confirm_item"
  end

  if brain and type(brain.completeGoal) == "function" then
    brain.completeGoal(true, "item_collected", {
      itemName = item.name,
      amount = gained,
      dropEntityId = item.entityId
    })
  end
  logInfo("COLLECT ITEM COMPLETE | item=" .. item.name .. " | amount=" .. tostring(gained))
  return true, "legacy_pickup_confirmed"
end

local function startNavigation(decision, context)
  context = type(context) == "table" and context or {}
  if type(navigation) ~= "table" or type(navigation.begin) ~= "function" then
    return false, "navigation_module_unavailable"
  end

  local intent = decision and decision.intent
  local selfPosition = context.sensorSelfPosition
  local target = nil

  if intent == "stay_near_player" then
    if context.playerVisible ~= true or type(context.playerPosition) ~= "table" then
      return false, "visible_player_position_unavailable"
    end
    local distance = tonumber(context.playerDistance)
    if not distance then return false, "player_distance_unavailable" end
    if distance <= 8.5 then
      if brain and type(brain.completeGoal) == "function" then
        brain.completeGoal(true, "already_within_follow_distance", {
          playerIdentity = context.playerIdentity,
          distance = distance
        })
      end
      return true, "already_within_follow_distance"
    end
    if type(selfPosition) ~= "table" then return false, "companion_position_unavailable" end

    local identity = tostring(context.playerIdentity or context.playerId or "nearest")
    local side = followSideByIdentity[identity]
    if side ~= -1 and side ~= 1 then
      side = selfPosition[1] <= context.playerPosition[1] and -1 or 1
      followSideByIdentity[identity] = side
    end
    target = {
      context.playerPosition[1] + side * 5.0,
      context.playerPosition[2]
    }
    logInfo("FOLLOW TARGET | player=" .. identity ..
      " | side=" .. tostring(side) ..
      " | distance=" .. string.format("%.2f", distance))
  elseif intent == "explore" then
    if type(selfPosition) ~= "table" then return false, "companion_position_unavailable" end
    local direction = math.random(0, 1) == 0 and -1 or 1
    local distance = math.random(7, 11)
    target = {
      selfPosition[1] + direction * distance,
      selfPosition[2]
    }
  else
    return false, "unsupported_navigation_intent"
  end

  local accepted, requestId = navigation.begin(intent, target, {
    playerIdentity = context.playerIdentity,
    playerName = context.playerName
  })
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
  brain.registerAction("collect_item", startCollectItem)
  brain.registerAction("explore", startNavigation, cancelNavigation)
  brain.registerAction("stay_near_player", startNavigation, cancelNavigation)

  if not installed then
    installed = true
    logInfo("READY | connected=socialize,collect_item,explore,stay_near_player | legacy=dialogue,pickup | navigation=behavior_tree | combat=not_connected")
  end
  return true
end

function Actions.update(dt)
  speechCooldown = math.max(0, speechCooldown - math.max(0, tonumber(dt) or 0))
  -- The installed pickup routine remains responsible for its own cadence.
end

Actions.version = "0.3.3"
CompanionAIActions = Actions
return Actions

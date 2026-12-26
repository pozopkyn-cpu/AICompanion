-- AICompanion integration hook for AI Brain v0.3.3
-- Load this file at the VERY END of companion.lua, after existing callbacks are defined.
-- AI Brain integration version 0.4.3.
--
-- companion.lua installs its legacy update wrapper inside extraInit().
-- Install the AI wrapper only AFTER that function has completed, otherwise the
-- legacy wrapper would overwrite the brain's update loop.

require "/npc/scripts/companion_memory.lua"
require "/npc/scripts/companion_personality.lua"
require "/npc/scripts/companion_goals.lua"
require "/npc/scripts/companion_brain.lua"
require "/npc/scripts/companion_resource_planner.lua"
require "/npc/scripts/companion_ai_context.lua"
require "/npc/scripts/companion_task_runtime.lua"
require "/npc/scripts/companion_build_planner.lua"
require "/npc/scripts/companion_navigation.lua"
require "/npc/scripts/companion_ai_actions.lua"

local aicMemory = CompanionMemory
local aicPersonality = CompanionPersonality
local aicGoals = CompanionGoals
local aicBrain = CompanionBrain
local aicContext = CompanionAIContext
local aicActions = CompanionAIActions

local previousExtraInit = extraInit
local aiUpdateInstalled = false

local function installAIUpdate()
  if aiUpdateInstalled then return true end

  -- Capture the FINAL callback, including the legacy equipment, combat,
  -- pickup, mining and world-interface update chain.
  local previousUpdate = update
  if type(previousUpdate) ~= "function" then
    if type(sb) == "table" and type(sb.logInfo) == "function" then
      sb.logInfo("[AICompanion][Integration] ERROR | update callback unavailable")
    end
    return false
  end

  update = function(dt)
    previousUpdate(dt)

    local context = aicContext.update(dt, {
      itemRadius = 8.0,
      dialogueRange = 12.0,
      resourceRadius = 6.0,
      resourceGatheringEnabled = true
    }, aicMemory)
    -- Distinguish player-directed mining from a Brain-owned ore task. The
    -- two systems must never issue competing movement or mining requests.
    local miningStatus = type(CompanionMining) == "table"
      and type(CompanionMining.getStatus) == "function"
      and CompanionMining.getStatus() or nil
    context.manualActionActive = type(miningStatus) == "table"
      and miningStatus.active == true and miningStatus.owner ~= "autonomous"
    context.autonomousMiningActive = type(miningStatus) == "table"
      and miningStatus.active == true and miningStatus.owner == "autonomous"
    -- Resolve completed asynchronous actions before the Brain scores the next
    -- intent; otherwise a vanished resource could cancel its own success.
    aicActions.update(dt, context)
    aicBrain.update(dt, context)
  end

  aiUpdateInstalled = true
  if type(sb) == "table" and type(sb.logInfo) == "function" then
    sb.logInfo("[AICompanion][Integration] UPDATE CHAIN INSTALLED | legacy+brain")
  end
  return true
end

function extraInit()
  -- First allow companion.lua to install all of its existing systems.
  if type(previousExtraInit) == "function" then
    previousExtraInit()
  end

  -- Then initialize the autonomous layer and its verified action adapters.
  aicBrain.init(aicMemory, aicPersonality, aicGoals)
  aicActions.install(aicBrain)
  installAIUpdate()

  if type(sb) == "table" and type(sb.logInfo) == "function" then
    sb.logInfo("[AICompanion] AI BRAIN INTEGRATED | v0.5.0 | taskRuntime=" .. tostring(type(CompanionTaskRuntime) == "table"))
  end
end

local function safeWorldCall(methodName, ...)
  if type(world) ~= "table" or type(world[methodName]) ~= "function" then return nil end
  local ok, result = pcall(world[methodName], ...)
  if ok then return result end
  return nil
end

-- Preserve the legacy interaction handler, then add an autobiographical entry
-- to the same player profile. The legacy handler remains the source of counters.
local previousHandleInteract = handleInteract
function handleInteract(args)
  local result
  if type(previousHandleInteract) == "function" then
    result = previousHandleInteract(args)
  end

  if type(args) == "table" and args.sourceId ~= nil then
    local uniqueId = safeWorldCall("entityUniqueId", args.sourceId)
    local identity = uniqueId or tostring(args.sourceId)
    local playerName = safeWorldCall("entityName", args.sourceId) or "Unknown player"
    aicBrain.rememberPlayerInteraction(identity, "interacted", {
      playerName = playerName
    }, 0, uniqueId ~= nil)
  end
  return result
end

-- The legacy damage handler already increases this player's aggression by the
-- confirmed damage amount. Record the event without applying aggression twice.
local previousDamage = damage
function damage(args)
  local result
  if type(previousDamage) == "function" then
    result = previousDamage(args)
  end

  if type(args) == "table" and args.sourceId ~= nil then
    local sourceType = safeWorldCall("entityType", args.sourceId)
    local damageAmount = tonumber(args.damage) or 0
    if sourceType == "player" and damageAmount > 0 then
      local uniqueId = safeWorldCall("entityUniqueId", args.sourceId)
      local identity = uniqueId or tostring(args.sourceId)
      local playerName = safeWorldCall("entityName", args.sourceId) or "Unknown player"
      aicBrain.rememberPlayerInteraction(identity, "attacked_companion", {
        playerName = playerName,
        damage = damageAmount,
        sourceKind = tostring(args.sourceKind or "unknown")
      }, 0, uniqueId ~= nil)
    end
  end
  return result
end

return true

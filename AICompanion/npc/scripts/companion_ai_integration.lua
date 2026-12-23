-- AICompanion integration hook for AI Brain v0.2.3
-- Load this file at the VERY END of companion.lua, after existing callbacks are defined.

require "/npc/scripts/companion_memory.lua"
require "/npc/scripts/companion_personality.lua"
require "/npc/scripts/companion_goals.lua"
require "/npc/scripts/companion_brain.lua"
require "/npc/scripts/companion_ai_context.lua"
require "/npc/scripts/companion_ai_actions.lua"

local aicMemory = CompanionMemory
local aicPersonality = CompanionPersonality
local aicGoals = CompanionGoals
local aicBrain = CompanionBrain
local aicContext = CompanionAIContext
local aicActions = CompanionAIActions

local previousExtraInit = extraInit
function extraInit()
  if type(previousExtraInit) == "function" then
    previousExtraInit()
  end
  aicBrain.init(aicMemory, aicPersonality, aicGoals)
  aicActions.install(aicBrain)
  if type(sb) == "table" and type(sb.logInfo) == "function" then
    sb.logInfo("[AICompanion] AI BRAIN INTEGRATED | v0.2.3")
  end
end

local previousUpdate = update
function update(dt)
  if type(previousUpdate) == "function" then
    previousUpdate(dt)
  end

  -- Match the radius of the existing legacy pickup routine. The brain must not
  -- select a pickup target that the current pickup system cannot reach.
  local context = aicContext.update(dt, { itemRadius = 3.0 }, aicMemory)
  aicBrain.update(dt, context)
  aicActions.update(dt, context)
end

local function safeWorldCall(methodName, ...)
  if type(world) ~= "table" or type(world[methodName]) ~= "function" then return nil end
  local ok, result = pcall(world[methodName], ...)
  if ok then return result end
  return nil
end

-- Existing per-player memory remains authoritative; the brain stores a separate
-- autobiographical event without incrementing legacy interaction counters again.
local previousHandleInteract = handleInteract
function handleInteract(args)
  local result
  if type(previousHandleInteract) == "function" then
    result = previousHandleInteract(args)
  end

  if type(args) == "table" and args.sourceId ~= nil then
    local uniqueId = safeWorldCall("entityUniqueId", args.sourceId)
    local playerName = safeWorldCall("entityName", args.sourceId)
    aicBrain.reportEvent("player_interaction", {
      playerIdentity = uniqueId or tostring(args.sourceId),
      playerName = playerName or "Unknown player"
    }, 1, 0.5)
  end
  return result
end

-- The legacy damage handler updates the relationship/aggression record. The brain
-- only receives a second, global learning signal after confirmed player damage.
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
      local playerName = safeWorldCall("entityName", args.sourceId) or "Unknown player"
      aicBrain.reportEvent("player_attacked", {
        playerIdentity = uniqueId or tostring(args.sourceId),
        playerName = playerName,
        damage = damageAmount,
        sourceKind = tostring(args.sourceKind or "unknown")
      }, 3, 1)
    end
  end
  return result
end

return true

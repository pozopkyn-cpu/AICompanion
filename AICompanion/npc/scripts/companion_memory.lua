-- AICompanion: autobiographical memory integrated with legacy playersMemory
-- Version: 0.3.0
-- IMPORTANT: player profiles remain in storage.playersMemory, the table already
-- used by the active companion.lua. This module must never fork that data.

local Memory = {}
local STORAGE_KEY = "aicMemoryV1"
local MAX_EVENTS = 100
local MAX_FACTS = 60
local MAX_PLAYER_HISTORY = 80
local sessionStarted = false

local function clamp(value, minimum, maximum)
  value = tonumber(value) or 0
  if value < minimum then return minimum end
  if value > maximum then return maximum end
  return value
end

local function safeString(value, fallback, limit)
  if type(value) ~= "string" then return fallback or "unknown" end
  limit = limit or 180
  if #value > limit then value = string.sub(value, 1, limit) end
  return value
end

local function cleanValue(value, depth)
  depth = depth or 0
  local kind = type(value)
  if kind == "string" then return safeString(value, "", 180) end
  if kind == "number" then
    if value ~= value or value == math.huge or value == -math.huge then return nil end
    return value
  end
  if kind == "boolean" then return value end
  if kind ~= "table" or depth >= 2 then return nil end

  local result, count = {}, 0
  for key, child in pairs(value) do
    local validKey = (type(key) == "string" and #key <= 48)
      or (type(key) == "number" and key >= 1 and key <= 32)
    if validKey and count < 24 then
      local cleaned = cleanValue(child, depth + 1)
      if cleaned ~= nil then
        result[key] = cleaned
        count = count + 1
      end
    end
  end
  return result
end

local function getStore()
  if type(storage) ~= "table" then return nil end
  if type(storage[STORAGE_KEY]) ~= "table" then
    storage[STORAGE_KEY] = {
      version = 2,
      sequence = 0,
      sessionNumber = 0,
      events = {},
      facts = {}
    }
  end
  local data = storage[STORAGE_KEY]
  data.version = 3
  data.sequence = tonumber(data.sequence) or 0
  data.sessionNumber = tonumber(data.sessionNumber) or 0
  if type(data.events) ~= "table" then data.events = {} end
  if type(data.facts) ~= "table" then data.facts = {} end
  return data
end

local function getPlayers()
  if type(storage) ~= "table" then return nil end
  if type(storage.playersMemory) ~= "table" then storage.playersMemory = {} end
  return storage.playersMemory
end

local function relationshipForAggression(aggression)
  aggression = tonumber(aggression) or 0
  -- Exact thresholds from the existing AICompanion relationship logic.
  if aggression <= 0 then return "friendly" end
  if aggression < 5 then return "cautious" end
  if aggression < 15 then return "angry" end
  return "hostile"
end

function Memory.init()
  return getStore() ~= nil and getPlayers() ~= nil
end

-- Invoked once by companionBrain.init(), never from update(dt).
function Memory.beginSession()
  local data = getStore()
  if not data then return nil end
  if not sessionStarted then
    data.sessionNumber = data.sessionNumber + 1
    sessionStarted = true
  end
  return data.sessionNumber
end

function Memory.recordEvent(kind, details, importance)
  local data = getStore()
  if not data then return nil end
  data.sequence = data.sequence + 1
  local event = {
    id = data.sequence,
    kind = safeString(kind, "unknown", 64),
    details = cleanValue(details or {}, 0) or {},
    importance = clamp(importance or 1, 0, 5)
  }
  table.insert(data.events, event)
  while #data.events > MAX_EVENTS do table.remove(data.events, 1) end
  return event.id
end

-- identity must be the same raw world.entityUniqueId() string used by
-- handleInteract(). If no unique ID exists, companion_ai_context passes tostring(entityId),
-- matching the existing session-only fallback in companion.lua.
function Memory.observePlayer(identity, displayName, entityId, stableIdentity)
  local data = getStore()
  local players = getPlayers()
  if not data or not players or identity == nil then return nil end

  local key = safeString(tostring(identity), "unknown", 128)
  local person = players[key]
  if type(person) ~= "table" then
    person = {
      name = safeString(displayName, "Unknown player", 64),
      interactions = 0,
      memories = {},
      recentEvents = {},
      facts = {},
      activities = {},
      items = {},
      dislikes = {},
      aggression = 0
    }
    players[key] = person
  end

  -- Preserve every legacy field and only add/update metadata.
  person.name = safeString(displayName, person.name or "Unknown player", 64)
  person.identityStable = stableIdentity == true
  person.currentEntityId = tonumber(entityId)
  person.lastSeenSession = data.sessionNumber
  local ok, timeValue = pcall(function()
    if type(world) == "table" and type(world.time) == "function" then return world.time() end
    return nil
  end)
  if ok and type(timeValue) == "number" then person.lastSeenWorldTime = timeValue end

  -- A proximity scan runs repeatedly. Count only one encounter per NPC session.
  if person.encounterCountedSession ~= data.sessionNumber then
    person.encounters = (tonumber(person.encounters) or 0) + 1
    person.encounterCountedSession = data.sessionNumber
  end

  if type(person.memories) ~= "table" then person.memories = {} end
  if type(person.recentEvents) ~= "table" then person.recentEvents = {} end
  if type(person.facts) ~= "table" then person.facts = {} end
  if type(person.activities) ~= "table" then person.activities = {} end
  if type(person.items) ~= "table" then person.items = {} end
  if type(person.dislikes) ~= "table" then person.dislikes = {} end
  person.interactions = tonumber(person.interactions) or 0
  person.aggression = math.max(0, tonumber(person.aggression) or 0)
  -- Bond is separate from aggression: a player can be familiar and trusted
  -- without changing the legacy combat/hostility thresholds.
  person.bond = clamp(person.bond or 0, -100, 100)
  person.bondEvents = math.max(0, tonumber(person.bondEvents) or 0)
  person.relationship = relationshipForAggression(person.aggression)
  return person
end

-- Record only an actual event, never a repeated proximity observation.
-- aggressionDelta is optional and should be non-zero only when the legacy gameplay
-- logic has confirmed an aggressive act that should affect its aggression score.
function Memory.recordPlayerInteraction(identity, interaction, details, aggressionDelta, stableIdentity)
  if identity == nil then return false end
  local key = safeString(tostring(identity), "unknown", 128)
  local person = Memory.getPlayer(key)
  if type(person) ~= "table" then
    person = Memory.observePlayer(key, "Unknown player", nil, stableIdentity == true)
  end
  if type(person) ~= "table" then return false end

  local kind = safeString(interaction, "unknown", 64)
  local delta = math.max(0, clamp(aggressionDelta or 0, 0, 100))
  person.aggression = math.max(0, (tonumber(person.aggression) or 0) + delta)
  person.relationship = relationshipForAggression(person.aggression)

  -- Build a player-specific relationship from confirmed events. This is
  -- intentionally independent of aggression so legacy hostility remains intact.
  local bondChanges = {
    interacted = 2,
    gave_gift = 8,
    helped_player = 10,
    protected_player = 10,
    attacked_companion = -25,
    abandoned_companion = -8
  }
  local bondChange = bondChanges[kind] or 0
  person.bond = clamp((tonumber(person.bond) or 0) + bondChange, -100, 100)
  if bondChange ~= 0 then
    person.bondEvents = (tonumber(person.bondEvents) or 0) + 1
    person.lastBondEvent = kind
    person.lastBondChange = bondChange
  end

  local payload = {
    kind = kind,
    details = cleanValue(details or {}, 0) or {},
    aggressionDelta = delta,
    bondChange = bondChange,
    bond = person.bond
  }
  local eventId = Memory.recordEvent("player_interaction", {
    playerIdentity = key,
    interaction = kind,
    aggressionDelta = delta,
    bondChange = bondChange,
    bond = person.bond,
    details = payload.details
  }, delta > 0 and 3 or 1)
  payload.eventId = eventId

  if type(person.recentEvents) ~= "table" then person.recentEvents = {} end
  if type(person.memories) ~= "table" then person.memories = {} end
  table.insert(person.recentEvents, payload)
  while #person.recentEvents > 10 do table.remove(person.recentEvents, 1) end
  table.insert(person.memories, payload)
  while #person.memories > MAX_PLAYER_HISTORY do table.remove(person.memories, 1) end
  return true
end

function Memory.getPlayer(identity)
  local players = getPlayers()
  if not players or identity == nil then return nil end
  return players[tostring(identity)]
end

function Memory.getPlayerRelationship(identity)
  local person = Memory.getPlayer(identity)
  if not person then return "unknown" end
  return relationshipForAggression(person.aggression)
end

function Memory.getPlayerBond(identity)
  local person = Memory.getPlayer(identity)
  if not person then return 0 end
  return clamp(person.bond or 0, -100, 100)
end

function Memory.getPlayerDisposition(identity)
  local bond = Memory.getPlayerBond(identity)
  if bond >= 65 then return "close_friend" end
  if bond >= 30 then return "trusted" end
  if bond >= 10 then return "acquaintance" end
  if bond <= -50 then return "deeply_distrusted" end
  if bond <= -20 then return "distrusted" end
  return "stranger"
end

function Memory.getRecentEvents(limit, kind)
  local data = getStore()
  if not data then return {} end
  local result = {}
  local maximum = clamp(limit or 10, 1, 40)
  for index = #data.events, 1, -1 do
    local event = data.events[index]
    if type(event) == "table" and (kind == nil or event.kind == kind) then
      table.insert(result, event)
      if #result >= maximum then break end
    end
  end
  return result
end

function Memory.rememberFact(key, value, confidence, source)
  local data = getStore()
  if not data or type(key) ~= "string" or key == "" or #key > 64 then return false end
  local cleaned = cleanValue(value, 0)
  if cleaned == nil then return false end
  data.facts[key] = {
    value = cleaned,
    confidence = clamp(confidence or 1, 0, 1),
    source = safeString(source, "observation", 64),
    eventId = data.sequence
  }
  local count = 0
  for _ in pairs(data.facts) do count = count + 1 end
  if count > MAX_FACTS then
    local oldestKey, oldestId = nil, math.huge
    for factKey, fact in pairs(data.facts) do
      local id = type(fact) == "table" and tonumber(fact.eventId) or 0
      if id < oldestId then oldestId, oldestKey = id, factKey end
    end
    if oldestKey then data.facts[oldestKey] = nil end
  end
  return true
end

function Memory.getFact(key)
  local data = getStore()
  local fact = data and data.facts[type(key) == "string" and key or ""]
  if type(fact) ~= "table" then return nil end
  return fact.value, fact.confidence, fact.source
end

function Memory.getSummary()
  local data = getStore()
  if not data then return { available = false, eventCount = 0, factCount = 0, playerCount = 0 } end
  local facts, players = 0, 0
  for _ in pairs(data.facts) do facts = facts + 1 end
  local profiles = getPlayers() or {}
  for _ in pairs(profiles) do players = players + 1 end
  return {
    available = true,
    eventCount = #data.events,
    factCount = facts,
    playerCount = players,
    sequence = data.sequence,
    sessionNumber = data.sessionNumber
  }
end

CompanionMemory = Memory
return Memory

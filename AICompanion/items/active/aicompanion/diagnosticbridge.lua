-- AICompanion World API v1 diagnostic bridge.
-- Primary fire: observe the nearby world.
-- Alt fire: ask the nearest AICompanion to mine the tile under the cursor.
-- Shift + alt fire: cancel the currently running action.
-- This bridge sends only named, schema-bound World API actions.

local POLL_INTERVAL = 0.35
local ACTION_TIMEOUT = 90

local function log(message, ...)
  local formatted = message
  if select("#", ...) > 0 then
    local ok, result = pcall(string.format, message, ...)
    if ok then formatted = result else formatted = message .. " | format error=" .. tostring(result) end
  end
  sb.logInfo("[AICompanion Bridge] " .. tostring(formatted))
end

local function count(value)
  if type(value) ~= "table" then return 0 end
  local n = 0
  for _ in pairs(value) do n = n + 1 end
  return n
end

local function findCompanion()
  local ownerPosition = mcontroller.position()
  local candidates = world.entityQuery(ownerPosition, 16, {
    includedTypes = {"npc"},
    order = "nearest"
  })

  local bestId, bestDistance
  for _, entityId in ipairs(candidates or {}) do
    if world.entityExists(entityId) and world.npcType(entityId) == "ai_companion" then
      local position = world.entityPosition(entityId)
      if position then
        local distance = world.magnitude(ownerPosition, position)
        if not bestDistance or distance < bestDistance then
          bestId, bestDistance = entityId, distance
        end
      end
    end
  end
  return bestId, bestDistance
end

local function getPlayerEntityId()
  if type(player) ~= "table" or type(player.id) ~= "function" then return nil end
  local ok, playerId = pcall(player.id)
  if not ok or type(playerId) ~= "number" then return nil end
  return playerId
end

local function getAimedTile()
  if type(activeItem) ~= "table" or type(activeItem.ownerAimPosition) ~= "function" then
    return nil, "ownerAimPosition_unavailable"
  end
  local ok, aim = pcall(activeItem.ownerAimPosition)
  if not ok or type(aim) ~= "table" or type(aim[1]) ~= "number" or type(aim[2]) ~= "number" then
    return nil, "invalid_aim_position"
  end
  return { math.floor(aim[1]), math.floor(aim[2]) }
end

local function getAimedPlant(tile)
  if type(world) ~= "table" or type(world.entityQuery) ~= "function" or
     type(world.objectSpaces) ~= "function" then
    return nil
  end

  -- Plants (procedural trees and hanging vines) are separate world entities.
  -- Query by their meta bounding box so a click on the canopy can still find
  -- the plant even when its entity origin is down at the trunk/root.
  local aimPosition = { tile[1] + 0.5, tile[2] + 0.5 }
  local ok, ids = pcall(world.entityQuery, aimPosition, 1.5, {
    includedTypes = { "plant" },
    boundMode = "metaboundbox",
    order = "nearest"
  })
  if not ok or type(ids) ~= "table" then return nil end

  for _, plantId in ipairs(ids) do
    local spacesOk, spaces = pcall(world.objectSpaces, plantId)
    if spacesOk and type(spaces) == "table" and #spaces > 0 then
      local origin
      if type(world.entityPosition) == "function" then
        local positionOk, position = pcall(world.entityPosition, plantId)
        if positionOk and type(position) == "table" and
           type(position[1]) == "number" and type(position[2]) == "number" then
          origin = position
        end
      end

      -- objectSpaces can be absolute world cells or local offsets from origin.
      -- A nearby plant is selected only if the cursor tile belongs to it.
      for _, space in ipairs(spaces) do
        if type(space) == "table" and
           type(space[1]) == "number" and type(space[2]) == "number" then
          local x, y = math.floor(space[1]), math.floor(space[2])
          if x == tile[1] and y == tile[2] then return plantId end
          if origin then
            x = math.floor(origin[1] + space[1])
            y = math.floor(origin[2] + space[2])
            if x == tile[1] and y == tile[2] then return plantId end
          end
        end
      end
    end
  end
  return nil
end

local function sendRequest(targetId, senderId, actionName, args, label)
  self.pendingLabel = label
  self.pendingTargetId = targetId
  self.pending = world.sendEntityMessage(
    targetId, "companionWorldRequest", senderId, actionName, args
  )
  self.pendingStartedAt = world.time and world.time() or 0
end

function init()
  self.pending = nil
  self.pendingLabel = nil
  self.actionId = nil
  self.actionNpcId = nil
  self.actionElapsed = 0
  self.cooldown = 0
  self.pollTimer = 0
  log("READY | v0.3.7 | primary=observe | alt=mine_tile_or_plant | shift+alt=stop_action")
end

function activate(fireMode, shiftHeld)
  if self.cooldown > 0 then return end
  if self.pending then
    log("BUSY | waiting for transport response | command=%s", tostring(self.pendingLabel))
    return
  end

  local targetId, distance = findCompanion()
  if not targetId then
    log("NO TARGET | ai_companion not found within 16 tiles")
    self.cooldown = 0.4
    return
  end

  local senderId = getPlayerEntityId()
  if not senderId then
    log("ERROR | player.id() did not return a numeric entity ID")
    self.cooldown = 0.4
    return
  end

  if fireMode == "alt" then
    if self.actionId and shiftHeld then
      sendRequest(self.actionNpcId or targetId, senderId, "stop_action", {}, "stop_action")
      log("SENT | command=stop_action | actionId=%s", tostring(self.actionId))
    elseif self.actionId then
      log("BUSY | action=%s is still running; use shift+alt to cancel", tostring(self.actionId))
    else
      local tile, reason = getAimedTile()
      if not tile then
        log("MINE REJECTED | %s", tostring(reason))
      else
        local plantId = getAimedPlant(tile)
        if plantId then
          sendRequest(targetId, senderId, "mine_plant", {
            plantId = plantId,
            position = tile
          }, "mine_plant")
          log("AIM TARGET | kind=plant | plantId=%s | tile=%d,%d", tostring(plantId), tile[1], tile[2])
          log("SENT | command=mine_plant | plantId=%s | cursorTile=%d,%d | npcId=%s | playerId=%s | distance=%.2f",
            tostring(plantId), tile[1], tile[2], targetId, senderId, distance or -1)
        else
          sendRequest(targetId, senderId, "mine_tile", {
            position = tile,
            layer = "foreground"
          }, "mine_tile")
          log("AIM TARGET | kind=tile | tile=%d,%d | layer=foreground", tile[1], tile[2])
          log("SENT | command=mine_tile | tile=%d,%d | npcId=%s | playerId=%s | distance=%.2f",
            tile[1], tile[2], targetId, senderId, distance or -1)
        end
      end
    end
  else
    self.pendingLabel = "observe"
    self.pendingTargetId = targetId
    self.pending = world.sendEntityMessage(
      targetId, "companionWorldObserve", senderId,
      { radius = 12, tileRadius = 3 }
    )
    self.pendingStartedAt = world.time and world.time() or 0
    log("SENT | command=observe | npcId=%s | playerId=%s | distance=%.2f",
      targetId, senderId, distance or -1)
  end

  self.cooldown = 0.4
end

local function processResponse(label, response)
  if type(response) ~= "table" then
    log("INVALID RESPONSE | command=%s | type=%s | value=%s", label, type(response), tostring(response))
    return
  end

  if label == "observe" then
    local observation = response.observation or {}
    log("RESPONSE | observe | ok=%s | apiVersion=%s | observationId=%s | entities=%d | objects=%d | plants=%d | tiles=%d | inventorySlots=%d",
      tostring(response.ok), tostring(observation.apiVersion), tostring(observation.observationId),
      count(observation.entities), count(observation.objects), count(observation.plants),
      count(observation.nearbyTiles), count(observation.inventory and observation.inventory.items))
    return
  end

  if label == "mine_tile" or label == "mine_plant" then
    if response.accepted ~= true then
      log("ACTION REJECTED | %s | error=%s | actionId=%s",
        label, tostring(response.error), tostring(response.actionId))
      return
    end
    if response.status == "running" then
      self.actionId = response.actionId
      self.actionNpcId = self.pendingTargetId
      self.actionElapsed = 0
      self.pollTimer = 0
      log("ACTION ACCEPTED | %s | actionId=%s | status=running", label, tostring(self.actionId))
    else
      self.actionId = nil
      self.actionNpcId = nil
      log("ACTION RESULT | %s | actionId=%s | status=%s | result=%s",
        label, tostring(response.actionId), tostring(response.status), tostring(response.result and response.result.ok))
    end
    return
  end

  if label == "poll" then
    if response.found ~= true then
      log("POLL ERROR | actionId=%s | error=%s", tostring(self.actionId), tostring(response.error))
      self.actionId = nil
      self.actionNpcId = nil
      self.actionElapsed = 0
      return
    end
    if response.status == "completed" or response.status == "failed" or response.status == "cancelled" then
      local result = response.result or {}
      log("ACTION FINISHED | name=%s | actionId=%s | status=%s | mined=%s | targetCleared=%s | felled=%s | reason=%s | error=%s",
        tostring(response.name), tostring(response.actionId), tostring(response.status),
        tostring(result.mined), tostring(result.targetCleared), tostring(result.felled),
        tostring(result.reason), tostring(response.error))
      self.actionId = nil
      self.actionNpcId = nil
      self.actionElapsed = 0
    end
    return
  end

  if label == "stop_action" then
    log("STOP RESPONSE | accepted=%s | status=%s | error=%s",
      tostring(response.accepted), tostring(response.status), tostring(response.error))
    if response.accepted then
      self.actionId = nil
      self.actionNpcId = nil
      self.actionElapsed = 0
      self.pollTimer = 0
    end
    return
  end
end

function update(dt, fireMode, shiftHeld)
  self.cooldown = math.max(0, self.cooldown - dt)
  self.pollTimer = math.max(0, self.pollTimer - dt)
  if self.actionId then self.actionElapsed = (self.actionElapsed or 0) + dt end

  if self.pending and self.pending:finished() then
    local label = self.pendingLabel or "unknown"
    local ok, response = pcall(function() return self.pending:result() end)
    self.pending = nil
    self.pendingLabel = nil
    if not ok then
      log("TRANSPORT ERROR | command=%s | error=%s", label, tostring(response))
    else
      processResponse(label, response)
    end
  end

  if self.actionId and self.actionElapsed >= ACTION_TIMEOUT and not self.pending then
    log("ACTION TIMEOUT | actionId=%s | requesting stop", tostring(self.actionId))
    local targetId = self.actionNpcId
    local senderId = getPlayerEntityId()
    if targetId and world.entityExists(targetId) and senderId then
      sendRequest(targetId, senderId, "stop_action", {}, "stop_action")
    else
      self.actionId = nil
      self.actionNpcId = nil
      self.actionElapsed = 0
    end
    return
  end

  if self.actionId and not self.pending and self.pollTimer <= 0 then
    local targetId = self.actionNpcId
    local senderId = getPlayerEntityId()
    if not targetId or not senderId then
      log("POLL PAUSED | companion or player unavailable")
      self.pollTimer = 1.0
      return
    end
    self.pendingLabel = "poll"
    self.pending = world.sendEntityMessage(
      targetId, "companionWorldPoll", senderId, self.actionId
    )
    self.pollTimer = POLL_INTERVAL
  end
end

function uninit()
  self.pending = nil
  self.pendingLabel = nil
  self.actionId = nil
  self.actionNpcId = nil
  self.actionElapsed = 0
end

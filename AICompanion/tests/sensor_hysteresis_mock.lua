-- AICompanion v0.4.3 sensor and item-approach regression test
-- Run from the AICompanion mod root:
--   lua tests/sensor_hysteresis_mock.lua

local queryMode = "empty"
local itemAvailable = false
local itemDistance = 4.5
local toolDropAvailable = false
local toolDropDistance = 6.0
local playerId = 77
world = {
  playerQuery = function()
    if queryMode == "error" then error("temporary_query_error") end
    if queryMode == "player" then return { playerId } end
    return {}
  end,
  monsterQuery = function() return {} end,
  itemDropQuery = function()
    if not itemAvailable then return {} end
    return toolDropAvailable and { 99, 100 } or { 99 }
  end,
  itemDropItem = function(id)
    if id == 99 then return { name = "test_item", count = 1 } end
    if id == 100 then return { name = "copperpickaxe", count = 1 } end
    return nil
  end,
  objectQuery = function() return {} end,
  entityHealth = function() return { 100, 100 } end,
  entityAggressive = function() return false end,
  entityCanDamage = function() return false end,
  entityPosition = function(id)
    if id == 99 then return { itemDistance, 0 } end
    if id == 100 then return { toolDropDistance, 0 } end
    return { 2, 0 }
  end,
  entityUniqueId = function(id) return "player-unique-id" end,
  entityName = function(id) return "Test Player" end,
  magnitude = function(a, b)
    local dx, dy = a[1] - b[1], a[2] - b[2]
    return math.sqrt(dx * dx + dy * dy)
  end
}
entity = {
  id = function() return 10 end,
  position = function() return { 0, 0 } end,
  entityInSight = function() return true end
}
storage = { companionInventory = { slots = {}, capacity = 20 } }
root = {
  itemType = function(name)
    return name == "copperpickaxe" and "miningtool" or "material"
  end
}
CompanionMining = { canMine = function() return false end }
sb = { logInfo = function() end }

local Context = dofile("npc/scripts/companion_ai_context.lua")
local first = Context.buildNow({}, nil)
assert(first.sensorPlayerQueryOk and first.sensorPlayerCount == 0, "first query should be a successful empty result")
assert(first.sensorNoPlayersConfirmed == false, "one empty query must not confirm an empty area")
local second = Context.buildNow({}, nil)
assert(second.sensorNoPlayersConfirmed == false, "two empty queries must not confirm an empty area")
local third = Context.buildNow({}, nil)
assert(third.sensorNoPlayersConfirmed == true, "three seconds of empty queries should confirm an empty area")

queryMode = "error"
local failed = Context.buildNow({}, nil)
assert(failed.sensorPlayerQueryOk == false, "query failure should be visible")
assert(failed.sensorNoPlayersConfirmed == false, "query failure must clear empty-area confirmation")

queryMode = "player"
local found = Context.buildNow({}, nil)
assert(found.sensorPlayerCount == 1 and found.playerVisible == true, "visible player should be detected")
assert(found.sensorNoPlayersConfirmed == false, "finding a player must clear empty-area confirmation")

queryMode = "empty"
local afterPlayer = Context.buildNow({}, nil)
assert(afterPlayer.sensorNoPlayersConfirmed == false, "empty confirmation must restart after player detection")

itemAvailable = true
itemDistance = 4.5
local distantDrop = Context.buildNow({}, nil)
assert(distantDrop.nearbyItem ~= nil, "sensor should still retain a nearby drop observation")
assert(distantDrop.usefulItemNearby == true,
  "drop inside the approach radius should be eligible for navigation-based collection")

itemDistance = 8.5
local outOfRangeDrop = Context.buildNow({}, nil)
assert(outOfRangeDrop.nearbyItem == nil or outOfRangeDrop.usefulItemNearby == false,
  "drop beyond the eight-tile approach radius must not be selected")

itemDistance = 2.5
local reachableDrop = Context.buildNow({}, nil)
assert(reachableDrop.usefulItemNearby == true,
  "drop inside the legacy pickup radius should remain eligible for direct collection")

toolDropAvailable = true
local toolPriority = Context.buildNow({}, nil)
assert(toolPriority.nearbyItem and toolPriority.nearbyItem.name == "copperpickaxe",
  "a mining tool drop should outrank ordinary loot when no mining tool is usable")
assert(toolPriority.nearbyItem.itemRole == "mining_tool",
  "the prioritized drop should be classified as a mining tool")

print("PASS: sensor, pickup-range and mining-tool priority regression tests")

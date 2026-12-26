-- Run with lua5.4 tests/resource_planner_mock.lua
local currentPosition = { 0, 0 }
world = {
  magnitude = function(a, b)
    local dx, dy = a[1] - b[1], a[2] - b[2]
    return math.sqrt(dx * dx + dy * dy)
  end,
  radialTileQuery = function()
    return { { 1, 0 }, { 3, 0 }, { 2, 1 }, { 0, 4 } }
  end,
  material = function(position)
    local key = tostring(position[1]) .. ":" .. tostring(position[2])
    return ({ ["1:0"] = "dirt", ["3:0"] = "copperore",
      ["2:1"] = "goldore", ["0:4"] = "silverore" })[key] or false
  end,
  isTileProtected = function(position) return position[1] == 2 end
}
entity = { position = function() return currentPosition end }
CompanionMining = { canMine = function() return true end, getStatus = function() return { active = false } end }

dofile("npc/scripts/companion_resource_planner.lua")
local target, reason = CompanionResourcePlanner.findNearest({ 0, 0 }, 6)
assert(target and target.material == "copperore", "nearest allowed ore should be selected")
assert(target.position[1] == 3 and target.position[2] == 0, "nearest unprotected ore position expected")
assert(CompanionResourcePlanner.isAllowedMaterial("dirt") == false, "ordinary terrain must never be selected")
assert(CompanionResourcePlanner.isAllowedMaterial("copperore") == true, "ore whitelist expected")
assert(CompanionResourcePlanner.markFailed(target.position, "path_failed", 30), "failed target should be recorded")
local alternate = CompanionResourcePlanner.findNearest({ 0, 0 }, 6)
assert(alternate and alternate.material == "silverore", "planner should skip recently failed ore")
CompanionResourcePlanner.update(31)
local retried = CompanionResourcePlanner.findNearest({ 0, 0 }, 6)
assert(retried and retried.material == "copperore", "failed target should become eligible after cooldown")
print("resource_planner_mock: OK")

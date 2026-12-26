-- Run with lua5.4 tests/resource_planner_mock.lua
local materials = {
  ["1:0"] = "dirt",
  ["3:0"] = "copperore",
  ["2:1"] = "goldore",
  ["0:4"] = "silverore"
}
world = {
  magnitude = function(a, b)
    local dx, dy = a[1] - b[1], a[2] - b[2]
    return math.sqrt(dx * dx + dy * dy)
  end,
  material = function(position, layer)
    assert(layer == "foreground", "planner must scan foreground only")
    return materials[tostring(position[1]) .. ":" .. tostring(position[2])] or false
  end,
  isTileProtected = function(position) return position[1] == 2 end
}
entity = { position = function() return { 0, 0 } end }
local miningAvailable = true
CompanionMining = {
  canMine = function() return miningAvailable end,
  getStatus = function() return { active = false } end,
  getToolStatus = function()
    return miningAvailable
      and { available = true, reason = "ready", toolCount = 1, selectedTool = "copperpickaxe" }
      or { available = false, reason = "no_mining_tool_in_inventory", toolCount = 0 }
  end
}

dofile("npc/scripts/companion_resource_planner.lua")
local target, reason = CompanionResourcePlanner.findNearest({ 0, 0 }, 6)
assert(target and target.material == "copperore", "nearest allowed ore should be selected")
assert(target.position[1] == 3 and target.position[2] == 0, "nearest unprotected ore position expected")
assert(reason == "ore_found", "scan reason should explain successful selection")
local diagnostics = CompanionResourcePlanner.getDiagnostics()
assert(diagnostics.scanned > 0 and diagnostics.oreCandidates == 3, "bounded tile scan diagnostics expected")
assert(diagnostics.selectedTool == "copperpickaxe", "selected mining tool should be visible in diagnostics")
assert(CompanionResourcePlanner.isAllowedMaterial("dirt") == false, "ordinary terrain must never be selected")
assert(CompanionResourcePlanner.isAllowedMaterial("copperore") == true, "ore whitelist expected")

assert(CompanionResourcePlanner.markFailed(target.position, "path_failed", 30), "failed target should be recorded")
local alternate = CompanionResourcePlanner.findNearest({ 0, 0 }, 6)
assert(alternate and alternate.material == "silverore", "planner should skip recently failed and protected ore")
CompanionResourcePlanner.update(31)
local retried = CompanionResourcePlanner.findNearest({ 0, 0 }, 6)
assert(retried and retried.material == "copperore", "failed target should become eligible after cooldown")

miningAvailable = false
local noTool, noToolReason = CompanionResourcePlanner.findNearest({ 0, 0 }, 6)
assert(noTool == nil and noToolReason == "no_mining_tool_in_inventory",
  "planner must report a missing tool instead of silently appearing idle")
assert(CompanionResourcePlanner.getDiagnostics().toolCount == 0,
  "missing tool state should be included in diagnostics")

print("resource_planner_mock: OK")

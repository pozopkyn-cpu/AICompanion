-- Run with lua5.4 tests/build_plan_mock.lua
storage = {}
world = {
  time = function() return 100 end,
  material = function(position)
    if position[1] == 10 and position[2] == 20 then return "wood" end
    return false
  end
}
dofile("npc/scripts/companion_build_planner.lua")
local ok, plan = CompanionBuildPlanner.create("Small shelter", {
  { position = { 10, 20 }, material = "wood", layer = "foreground" },
  { position = { 11, 20 }, material = "wood", layer = "foreground" },
  { position = { 10, 21 }, material = "glass", layer = "foreground" }
})
assert(ok and plan.status == "planned", "plan should be created")
assert(storage.aicBuildPlanV1.active.steps[1].position[1] == 10,
  "persistent copy must retain nested tile coordinates")
assert(plan.requiredMaterials.wood == 2 and plan.requiredMaterials.glass == 1, "material totals expected")
local confirmed, nextPlan = CompanionBuildPlanner.confirmStep(1)
assert(confirmed and nextPlan.completed == 1 and nextPlan.status == "building", "step should be confirmed")
local wrong = CompanionBuildPlanner.confirmStep(2, "dirt")
assert(wrong == false, "wrong material must not advance plan")
assert(CompanionBuildPlanner.cancel("test") == true, "plan should be cancellable")
local duplicateOk, duplicateReason = CompanionBuildPlanner.create("bad", {
  { position = { 1, 1 }, material = "wood" },
  { position = { 1, 1 }, material = "wood" }
})
assert(duplicateOk == false and duplicateReason == "duplicate_position_2", "duplicate positions rejected")
print("build_plan_mock: OK")

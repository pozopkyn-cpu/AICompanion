-- AICompanion v0.4.3: navigation-based item collection regression test
-- Run from the AICompanion mod root: lua tests/collect_item_approach_mock.lua

local registered = {}
local pickupShouldSucceed = true
local navResults = {}
local taskCalls = { begin = 0, progress = 0, complete = 0, fail = 0, pause = 0 }
local brainResults = {}

storage = { companionInventory = { slots = {}, capacity = 20 } }
self = { companionPickupTimer = 7.5 }
entity = { id = function() return 42 end, position = function() return { 0, 0 } end }
sb = { logInfo = function() end }
world = {
  entityExists = function(id) return id == 99 or id == 100 end,
  entityPosition = function(id)
    if id == 99 then return { 5.5, 0 } end
    if id == 100 then return { 6.0, 0 } end
    return nil
  end
}

CompanionTaskRuntime = {
  begin = function(kind, target, metadata)
    taskCalls.begin = taskCalls.begin + 1
    return true, "task-" .. tostring(taskCalls.begin)
  end,
  progress = function(id, stage, progress, details)
    taskCalls.progress = taskCalls.progress + 1
    taskCalls.lastStage = stage
    return true
  end,
  complete = function(details)
    taskCalls.complete = taskCalls.complete + 1
    taskCalls.lastResult = details
    return true
  end,
  fail = function(reason, details)
    taskCalls.fail = taskCalls.fail + 1
    taskCalls.lastFailure = reason
    return true
  end,
  pause = function(id, reason) taskCalls.pause = taskCalls.pause + 1; return true end,
  update = function() end
}

CompanionBrain = {
  registerAction = function(intent, callback, cancel)
    registered[intent] = callback
    return true
  end,
  reportEvent = function() return true end,
  completeGoal = function(success, outcome, details)
    table.insert(brainResults, { success = success, outcome = outcome, details = details })
    return true
  end
}

local Navigation = dofile("npc/scripts/companion_navigation.lua")
local Actions = dofile("npc/scripts/companion_ai_actions.lua")

companionPickupUpdate = function()
  if pickupShouldSucceed then
    table.insert(storage.companionInventory.slots, { name = "test_item", count = 1 })
  end
end

assert(Actions.install(CompanionBrain), "action adapters should install")
assert(type(registered.collect_item) == "function", "collect_item adapter should be registered")

local accepted, detail = registered.collect_item({ intent = "collect_item" }, {
  nearbyItem = { entityId = 99, name = "test_item", count = 1, distance = 5.5, position = { 5.5, 0 } },
  sensorSelfPosition = { 0, 0 }
})
assert(accepted == true and string.find(detail, "approach_queued", 1, true),
  "a drop beyond three tiles should start an approach route")

local request = Navigation.getRequest()
assert(request and request.intent == "collect_item", "navigation should own the collect_item route")
assert(math.abs(request.position[1] - 4.25) < 0.01, "approach target should stop beside the item")
assert(taskCalls.begin == 1, "navigation should create a persistent collection task")
assert(Navigation.markRunning(request.id), "navigation request should enter running state")
assert(Navigation.finish(request.id, true, "arrived"), "navigation arrival should be recorded")
assert(taskCalls.progress == 1 and taskCalls.lastStage == "awaiting_pickup_confirmation",
  "arrival must leave the task open pending inventory confirmation")
assert(taskCalls.complete == 0 and #brainResults == 0,
  "arrival alone must not be reported as successful collection")

Actions.update(0.1)
assert(#storage.companionInventory.slots == 1, "pickup executor should add the item to inventory")
assert(taskCalls.complete == 1 and taskCalls.fail == 0, "confirmed pickup should complete the task")
assert(brainResults[1] and brainResults[1].success == true, "Brain should receive confirmed collection success")
assert(self.companionPickupTimer == 7.5, "manual pickup attempt must restore the legacy pickup timer")

pickupShouldSucceed = false
local accepted2 = registered.collect_item({ intent = "collect_item" }, {
  nearbyItem = { entityId = 100, name = "uncollected_item", count = 1, distance = 6.0, position = { 6.0, 0 } },
  sensorSelfPosition = { 0, 0 }
})
assert(accepted2 == true, "second distant item should start an approach route")
local request2 = Navigation.getRequest()
assert(request2 and Navigation.finish(request2.id, true, "arrived"), "second route should arrive")
Actions.update(0.1)
assert(taskCalls.fail == 1, "unconfirmed pickup must fail the task")
assert(brainResults[2] and brainResults[2].success == false, "Brain must not receive false pickup success")

print("PASS: navigation-based item collection and inventory confirmation")

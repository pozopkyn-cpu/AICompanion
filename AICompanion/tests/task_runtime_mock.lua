-- Run from the AICompanion mod root with a Lua interpreter:
-- lua tests/task_runtime_mock.lua
storage = {}
entity = { id = function() return 42 end }
sb = { logInfo = function() end }

local Tasks = dofile("npc/scripts/companion_task_runtime.lua")
local ok, id = Tasks.begin("investigate", { 10, 20 }, { poi = "test" })
assert(ok and id, "begin should create a task")
assert(Tasks.getActive().status == "running", "new task should run")
assert(Tasks.progress(id, "approaching", 0.4), "progress should update")
assert(Tasks.getActive().progress == 0.4, "progress should persist")
assert(Tasks.pause(id, "higher_priority_goal"), "running task should pause")
assert(Tasks.getActive().status == "paused", "task should be paused")
assert(Tasks.resume(id), "paused task should resume")
assert(Tasks.getActive().status == "running", "resumed task should run")
assert(Tasks.getActive().attempts == 2, "resume should increment the attempt count")
assert(Tasks.complete({ arrived = true }), "task should complete")
assert(Tasks.getActive() == nil, "completed task should leave active slot")
assert(Tasks.getTask(id).status == "completed", "completed task should be archived")

local ok2, id2 = Tasks.begin("explore", { 30, 40 }, {})
assert(ok2 and id2 ~= id, "second task should receive a unique id")
Tasks.update(1.5)
assert(Tasks.fail("pathfinding_failed"), "task failure should be recorded")
assert(Tasks.getTask(id2).failureReason == "pathfinding_failed", "failure reason should persist")

local ok3, id3 = Tasks.begin("mine", { 5, 6 }, { layer = "foreground" })
assert(ok3, "third task should start")
-- Simulate NPC reload: running tasks are restored as paused, never falsely resumed.
local saved = storage.companionTaskRuntime
storage.companionTaskRuntime = saved
local Reloaded = dofile("npc/scripts/companion_task_runtime.lua")
assert(Reloaded.getActive().status == "paused", "reload must pause an unfinished task")
assert(Reloaded.getActive().pauseReason == "npc_reinitialized", "reload reason should be explicit")
assert(Reloaded.resume(id3), "restored task should support explicit resume")
assert(Reloaded.cancel("user_stop"), "task should support cancellation")
assert(Reloaded.getTask(id3).status == "cancelled", "cancelled task should be archived")

print("PASS: task runtime lifecycle regression tests")

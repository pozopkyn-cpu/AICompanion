-- AICompanion v0.4.0 autonomy stability regression tests
-- Run from the AICompanion mod root:
--   lua tests/autonomy_stability_mock.lua

local Goals = dofile("npc/scripts/companion_goals.lua")
local personality = {
  getTrait = function(_, name)
    return 50
  end,
  getNeeds = function()
    return { discovery = 0, social = 100, autonomy = 0 }
  end,
  getMood = function()
    return "neutral", 0
  end
}

local function evaluate(distance, overrides)
  local context = {
    playerVisible = true,
    playerDistance = distance,
    playerIdentity = nil,
    sensorPlayerQueryOk = true,
    sensorPlayerCount = 1,
    dialogueRange = 12
  }
  for key, value in pairs(overrides or {}) do context[key] = value end
  return Goals.evaluate(context, personality, nil)
end

local outsideRange = evaluate(13.15)
assert(outsideRange.intent ~= "socialize",
  "socialize must not be selected outside the legacy 12-tile dialogue range")

local missingDistance = evaluate(nil)
assert(missingDistance.intent ~= "socialize",
  "socialize must not be selected when player distance is unknown")

local inRange = evaluate(8)
assert(inRange.intent == "socialize",
  "socialize should remain available when the player is visible and in range")

local resourceGoal = Goals.evaluate({
  resourceNearby = true,
  nearbyResource = { material = "copperore", position = { 5, 0 } },
  healthRatio = 1,
  threatLevel = 0,
  sensorPlayerQueryOk = true,
  sensorPlayerCount = 1,
  playerVisible = false
}, personality, nil)
assert(resourceGoal.intent == "gather_resource",
  "a safe discovered ore target should create an autonomous gathering goal")

local toolAcquisitionGoal = Goals.evaluate({
  usefulItemNearby = true,
  nearbyItem = { name = "copperpickaxe", itemRole = "mining_tool", distance = 5 },
  playerVisible = true,
  playerDistance = 2,
  speechReady = true,
  sensorPlayerQueryOk = true,
  sensorPlayerCount = 1
}, personality, nil)
assert(toolAcquisitionGoal.intent == "collect_item"
  and toolAcquisitionGoal.reason == "mining_tool_needed",
  "a needed mining tool should outrank routine socializing")

local manualTask = evaluate(5, { manualActionActive = true })
assert(manualTask.intent ~= "socialize",
  "manual player-directed actions must suppress autonomous social goals")

local cooldown = evaluate(5, { intentCooldowns = { socialize = 10 } })
assert(cooldown.intent ~= "socialize",
  "socialize must respect Brain cooldowns")

local manualTaskWithTargets = Goals.evaluate({
  manualActionActive = true,
  usefulItemNearby = true,
  pointOfInterest = true,
  sensorPlayerQueryOk = true,
  sensorPlayerCount = 0,
  explorationAllowed = true
}, personality, nil)
assert(manualTaskWithTargets.intent == "idle",
  "manual tasks must suppress autonomous pickup, investigation and exploration")

local queryFailed = Goals.evaluate({
  sensorPlayerQueryOk = false,
  sensorPlayerCount = 0,
  explorationAllowed = true
}, personality, nil)
assert(queryFailed.intent ~= "explore",
  "failed player queries must not trigger exploration")

local playerNearby = Goals.evaluate({
  sensorPlayerQueryOk = true,
  sensorPlayerCount = 1,
  playerVisible = false,
  explorationAllowed = true
}, personality, nil)
assert(playerNearby.intent ~= "explore",
  "a player behind terrain must not trigger autonomous wandering")

local emptyAreaUnconfirmed = Goals.evaluate({
  sensorPlayerQueryOk = true,
  sensorPlayerCount = 0,
  sensorNoPlayersConfirmed = false,
  explorationAllowed = true
}, personality, nil)
assert(emptyAreaUnconfirmed.intent ~= "explore",
  "a single empty player query must not trigger exploration")

local emptyAreaConfirmed = Goals.evaluate({
  sensorPlayerQueryOk = true,
  sensorPlayerCount = 0,
  sensorNoPlayersConfirmed = true,
  explorationAllowed = true
}, personality, nil)
assert(emptyAreaConfirmed.intent == "explore",
  "exploration should be allowed after the sensor confirms the area is empty")

local explorationBlocked = Goals.evaluate({
  sensorPlayerQueryOk = true,
  sensorPlayerCount = 0,
  explorationAllowed = false
}, personality, nil)
assert(explorationBlocked.intent ~= "explore",
  "exploration policy must be respected")

local Navigation = dofile("npc/scripts/companion_navigation.lua")
local accepted, requestId = Navigation.begin("explore", { 10, 20 }, {})
assert(accepted and requestId, "navigation request should be accepted")
Navigation.update(16)
local running = Navigation.getRequest()
assert(running and running.age >= 15,
  "navigation request age should be observable")
assert(Navigation.cancel("higher_priority_goal"),
  "navigation cancellation should be recorded")
Navigation.update(15)
local cancelled = Navigation.getRequest()
assert(cancelled and cancelled.cancelRequested and cancelled.age >= 30,
  "cancelled in-flight request should remain visible until behavior returns")
assert(Navigation.finish(requestId, true, "arrived"),
  "cancelled request should finish when native path action returns")
local result = Navigation.getLastResult()
assert(result.status == "cancelled",
  "late path success must not turn a cancelled request into success")

local rememberedFacts, learnedEvents = {}, {}
CompanionBrain = {
  rememberFact = function(key, value, confidence, source)
    rememberedFacts[key] = { value = value, confidence = confidence, source = source }
    return true
  end,
  reportEvent = function(kind, details)
    learnedEvents[#learnedEvents + 1] = { kind = kind, details = details }
    return true
  end,
  completeGoal = function(success, outcome, details)
    return success == true
  end
}
local investigateAccepted, investigateId = Navigation.begin("investigate", { 30, 40 }, {
  pointOfInterestKey = "poi:ancientconsole:30:40",
  pointOfInterestName = "ancientconsole"
})
assert(investigateAccepted, "investigation navigation should start")
Navigation.update(2)
assert(Navigation.finish(investigateId, true, "arrived"),
  "investigation should finish after arrival")
assert(rememberedFacts["poi:ancientconsole:30:40"] ~= nil,
  "successfully investigated object should be remembered")
assert(#learnedEvents == 1 and learnedEvents[1].kind == "unfamiliar_object_seen",
  "successful investigation should feed personality learning")

print("PASS: autonomy stability regression tests")

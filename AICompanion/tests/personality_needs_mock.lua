-- AICompanion v0.3.13: persistent personality needs regression test
-- Run from the AICompanion mod root: lua tests/personality_needs_mock.lua

storage = {}
local Personality = dofile("npc/scripts/companion_personality.lua")
assert(Personality.init() == true, "personality should initialize")

local initial = Personality.getNeeds()
assert(type(initial.discovery) == "number", "discovery need should exist")
assert(type(initial.social) == "number", "social need should exist")
assert(type(initial.autonomy) == "number", "autonomy need should exist")

local before = initial.discovery
for _ = 1, 10 do Personality.update(10) end
local grown = Personality.getNeeds()
assert(grown.discovery > before, "discovery need should grow with time")
assert(grown.discovery <= 100, "discovery need must stay bounded")

local beforeSocial = grown.social
assert(Personality.satisfyNeed("social", 12) == true, "social need should be satisfiable")
local afterSocial = Personality.getNeeds().social
assert(afterSocial <= beforeSocial - 11.99, "social need should decrease by requested amount")

assert(Personality.satisfyNeed("missing", 10) == false, "unknown needs must be rejected")
assert(Personality.satisfyNeed("autonomy", 1000) == true, "large satisfaction should be clamped")
assert(Personality.getNeeds().autonomy == 0, "need should clamp at zero")

local summary = Personality.getProfileSummary()
assert(type(summary.needs) == "table", "profile summary should expose needs")
assert(summary.needs.discovery == Personality.getNeeds().discovery, "summary should expose live values")

-- Reloading the module must retain the profile in NPC storage.
local savedDiscovery = Personality.getNeeds().discovery
local Reloaded = dofile("npc/scripts/companion_personality.lua")
assert(Reloaded.getNeeds().discovery == savedDiscovery, "needs should persist in storage")

-- Verify that accumulated drives actually influence the scorer.
local Goals = dofile("npc/scripts/companion_goals.lua")
local mockPersonality = {
  getTrait = function() return 50 end,
  getMood = function() return "neutral", 0 end,
  getNeeds = function() return { discovery = 0, social = 0, autonomy = 0 } end
}
local emptyMemory = nil
local aloneContext = {
  sensorPlayerQueryOk = true,
  sensorPlayerCount = 0,
  sensorNoPlayersConfirmed = true,
  explorationAllowed = true,
  playerVisible = false
}
local lowExplore = Goals.evaluate(aloneContext, mockPersonality, emptyMemory)
mockPersonality.getNeeds = function()
  return { discovery = 100, social = 0, autonomy = 100 }
end
local highExplore = Goals.evaluate(aloneContext, mockPersonality, emptyMemory)
assert(highExplore.intent == "explore", "exploration drive should select explore when no players are nearby")
assert(highExplore.score > lowExplore.score, "discovery/autonomy drives should raise exploration priority")

local nearPlayerContext = {
  playerVisible = true,
  playerDistance = 3,
  playerIdentity = nil,
  sensorPlayerQueryOk = true,
  sensorPlayerCount = 1
}
mockPersonality.getNeeds = function()
  return { discovery = 0, social = 0, autonomy = 0 }
end
local lowSocial = Goals.evaluate(nearPlayerContext, mockPersonality, emptyMemory)
mockPersonality.getNeeds = function()
  return { discovery = 0, social = 100, autonomy = 0 }
end
local highSocial = Goals.evaluate(nearPlayerContext, mockPersonality, emptyMemory)
assert(highSocial.intent == "socialize", "social drive should support socializing when a player is visible")
assert(highSocial.score > lowSocial.score, "social drive should raise social goal priority")

print("PASS: personality motivational needs and goal scoring")

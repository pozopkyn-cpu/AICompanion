-- Focused regression test for player-specific bond memory.
-- Run from the AICompanion mod root with a Lua interpreter:
--   lua tests/companion_memory_bond_mock.lua

storage = { playersMemory = {} }
world = {
  time = function() return 123.5 end
}

local Memory = dofile("npc/scripts/companion_memory.lua")
assert(Memory.init(), "memory should initialize")
Memory.beginSession()

local player = Memory.observePlayer("player-uuid", "Test Player", 42, true)
assert(player ~= nil, "player profile should be created")
assert(Memory.getPlayerBond("player-uuid") == 0, "new player bond should start neutral")
assert(Memory.getPlayerDisposition("player-uuid") == "stranger")

assert(Memory.recordPlayerInteraction("player-uuid", "interacted", {}, 0, true))
assert(Memory.getPlayerBond("player-uuid") == 2, "interaction should add 2 bond")

assert(Memory.recordPlayerInteraction("player-uuid", "gave_gift", {}, 0, true))
assert(Memory.getPlayerBond("player-uuid") == 10, "gift should add 8 bond")
assert(Memory.getPlayerDisposition("player-uuid") == "acquaintance")

assert(Memory.recordPlayerInteraction("player-uuid", "helped_player", {}, 0, true))
assert(Memory.getPlayerBond("player-uuid") == 20, "help should add 10 bond")

assert(Memory.recordPlayerInteraction("player-uuid", "attacked_companion", {}, 0, true))
assert(Memory.getPlayerBond("player-uuid") == -5, "attack should subtract 25 bond")
assert(Memory.getPlayerRelationship("player-uuid") == "friendly",
  "bond must not overwrite legacy aggression relationship")

assert(Memory.recordPlayerInteraction("player-uuid", "attacked_companion", {}, 2, true))
assert(Memory.getPlayerBond("player-uuid") == -30, "repeated attack should lower bond")
assert(Memory.getPlayerRelationship("player-uuid") == "cautious",
  "aggression thresholds must remain unchanged")
assert(Memory.getPlayerDisposition("player-uuid") == "distrusted")

for _ = 1, 10 do
  Memory.recordPlayerInteraction("player-uuid", "attacked_companion", {}, 0, true)
end
assert(Memory.getPlayerBond("player-uuid") == -100, "bond must clamp at -100")

for _ = 1, 30 do
  Memory.recordPlayerInteraction("player-uuid", "helped_player", {}, 0, true)
end
assert(Memory.getPlayerBond("player-uuid") >= -100
  and Memory.getPlayerBond("player-uuid") <= 100, "bond must remain bounded")

local summary = Memory.getSummary()
assert(summary.available and summary.playerCount == 1, "legacy player profile should remain singular")
print("PASS: companion memory bond regression tests")

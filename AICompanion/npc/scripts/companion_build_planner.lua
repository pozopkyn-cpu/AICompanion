-- AICompanion build planner v0.5.0
-- This module creates and tracks bounded blueprints. It does NOT place tiles.
-- Placement remains disabled until a separately tested, inventory-aware adapter exists.

local Planner = {}
local STORAGE_KEY = "aicBuildPlanV1"
local MAX_STEPS = 128
local MAX_HISTORY = 8

local function copy(value, depth)
  depth = depth or 0
  if depth > 6 then return nil end
  local kind = type(value)
  if kind == "string" or kind == "number" or kind == "boolean" then return value end
  if kind ~= "table" then return nil end
  local result, count = {}, 0
  for key, item in pairs(value) do
    if (type(key) == "string" or type(key) == "number") and count < 256 then
      local child = copy(item, depth + 1)
      if child ~= nil then result[key] = child; count = count + 1 end
    end
  end
  return result
end

local function store()
  if type(storage) ~= "table" then return nil end
  if type(storage[STORAGE_KEY]) ~= "table" then
    storage[STORAGE_KEY] = { version = 1, sequence = 0, active = nil, history = {} }
  end
  local data = storage[STORAGE_KEY]
  if type(data.history) ~= "table" then data.history = {} end
  data.sequence = math.max(0, tonumber(data.sequence) or 0)
  return data
end

local function persist(data)
  if type(storage) ~= "table" then return false end
  storage[STORAGE_KEY] = copy(data)
  return true
end

local function log(message)
  if type(sb) == "table" and type(sb.logInfo) == "function" then
    sb.logInfo("[AICompanion][BuildPlan] " .. tostring(message))
  end
end

local function validStep(step)
  if type(step) ~= "table" or type(step.position) ~= "table"
    or type(step.position[1]) ~= "number" or type(step.position[2]) ~= "number"
    or type(step.material) ~= "string" or step.material == "" or #step.material > 64 then
    return false
  end
  if step.position[1] ~= math.floor(step.position[1])
    or step.position[2] ~= math.floor(step.position[2]) then return false end
  local layer = step.layer or "foreground"
  return layer == "foreground" or layer == "background"
end

function Planner.create(name, steps)
  local data = store()
  if not data then return false, "storage_unavailable" end
  if type(steps) ~= "table" or #steps < 1 or #steps > MAX_STEPS then
    return false, "invalid_step_count"
  end
  if data.active and (data.active.status == "planned" or data.active.status == "building"
    or data.active.status == "paused") then
    return false, "another_build_plan_is_active"
  end

  local normalized, required, seen = {}, {}, {}
  for index, step in ipairs(steps) do
    if not validStep(step) then return false, "invalid_step_" .. tostring(index) end
    local layer = step.layer or "foreground"
    local x, y = math.floor(step.position[1]), math.floor(step.position[2])
    local key = layer .. ":" .. tostring(x) .. ":" .. tostring(y)
    if seen[key] then return false, "duplicate_position_" .. tostring(index) end
    seen[key] = true
    normalized[index] = { index = index, position = { x, y }, layer = layer,
      material = step.material, status = "pending" }
    required[step.material] = (required[step.material] or 0) + 1
  end

  data.sequence = data.sequence + 1
  data.active = {
    id = "build-" .. tostring(data.sequence),
    name = type(name) == "string" and string.sub(name, 1, 64) or "Unnamed blueprint",
    status = "planned",
    steps = normalized,
    requiredMaterials = required,
    completed = 0,
    currentStep = 1
  }
  persist(data)
  log("CREATED | id=" .. data.active.id .. " | steps=" .. tostring(#normalized))
  return true, copy(data.active)
end

function Planner.getStatus()
  local data = store()
  return data and copy(data.active) or nil
end

function Planner.confirmStep(stepIndex)
  local data = store()
  local plan = data and data.active
  if not plan then return false, "no_active_build_plan" end
  if plan.status ~= "planned" and plan.status ~= "building" then
    return false, "build_plan_not_confirmable"
  end
  local index = tonumber(stepIndex) or plan.currentStep
  if index ~= plan.currentStep then return false, "unexpected_step_index" end
  local step = plan.steps[index]
  if not step then return false, "step_not_found" end
  if type(world) ~= "table" or type(world.material) ~= "function" then
    return false, "material_observation_unavailable"
  end
  local ok, observedMaterial = pcall(world.material, step.position, step.layer)
  if not ok or observedMaterial ~= step.material then
    return false, "placed_material_not_confirmed"
  end

  step.status = "completed"
  plan.completed = plan.completed + 1
  plan.currentStep = plan.currentStep + 1
  plan.status = plan.completed >= #plan.steps and "completed" or "building"
  persist(data)
  log("STEP CONFIRMED | id=" .. plan.id .. " | step=" .. tostring(index))
  return true, copy(plan)
end

function Planner.cancel(reason)
  local data = store()
  local plan = data and data.active
  if not plan then return false, "no_active_build_plan" end
  plan.status = "cancelled"
  plan.cancelReason = tostring(reason or "cancelled")
  table.insert(data.history, 1, copy(plan))
  while #data.history > MAX_HISTORY do table.remove(data.history) end
  data.active = nil
  persist(data)
  log("CANCELLED | " .. plan.id .. " | " .. plan.cancelReason)
  return true
end

function Planner.getHistory()
  local data = store()
  return data and copy(data.history) or {}
end

Planner.version = "0.5.0"
CompanionBuildPlanner = Planner
return Planner

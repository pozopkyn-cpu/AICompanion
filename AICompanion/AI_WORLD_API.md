# AICompanion World API — v1

## Purpose

This is the stable boundary between an AI controller and Starbound. The controller should not call raw Starbound APIs or manipulate NPC internals directly. It should:

1. Request an observation.
2. Choose an action from the advertised capabilities.
3. Submit a named action with structured arguments.
4. Poll the returned action ID.
5. Use the result/error to update its plan and memory.

Game mechanics remain adapters behind this API. This keeps the future AI model replaceable without rewriting mining, navigation, inventory, object interaction, or construction systems.

**Important:** this update creates the in-game Lua API and message boundary. It does not connect an external language model or AI service yet.

## Observation

Local Lua call:

```lua
local observation = companionWorldObserve({
  radius = 12,
  tileRadius = 5,
  tile = { position = { 100, 64 }, layer = "foreground" }
})
```

Entity message: `companionWorldObserve(options)`

The response includes:

- `apiVersion`: contract version.
- `observationId`: monotonically increasing observation number for this NPC runtime.
- `self`: NPC entity ID, position, facing direction.
- `entities`: nearby players, NPCs, monsters, and item-drop entities. NPCs/monsters additionally expose species, health, aggression, damage team, held hand items, and whether the companion can damage the target when the corresponding engine APIs return data.
- `objects`: nearby world objects from the dedicated `world.objectQuery` API. Entries include ID, name, position, distance, object parameters where available, loungeable occupancy where supported, and recognized safe interaction adapters (door, switch, container), and read-only NPC-toy availability/influence/stand-position data where exposed.
- `nearbyTiles`: nearby foreground/background tiles, material IDs/names, and protection state where available.
- `inventory`: capacity and item slot summaries.
- `memory`: persistent agent goal, bounded key/value facts, and the latest 16 events.
- `capabilities`: actions currently available or explicitly not implemented.
- `currentActionId`: currently running action, if any.
- Optional `tile`: detailed inspection result for a requested tile.

Observation radii are clamped by the game-side adapter. Tile scans have a separate small radius cap to avoid expensive world dumps.

## Actions

### `mine_tile`

```lua
local accepted = companionWorldRequest("mine_tile", {
  position = { 100, 64 },
  layer = "foreground"
})
```

The action is asynchronous. If accepted, it returns an `actionId` and `status = "running"`. The existing mining behavior handles pathfinding and the mining adapter handles tile damage. Poll it:

```lua
local result = companionWorldPoll(accepted.actionId)
```

Terminal statuses are `completed`, `failed`, or `cancelled`. A successful result includes `mined = true`; failures include a reason such as `protected tile`, `no usable mining tool`, `pathfinding failed repeatedly`, or `tile rejected damage`.

### `inspect_tile`

```lua
local result = companionWorldRequest("inspect_tile", {
  position = { 100, 64 },
  layer = "foreground"
})
```

Returns material, empty/loaded state, and protection state where available.

### `inspect_object`

```lua
local result = companionWorldRequest("inspect_object", {
  objectId = 12345
})
```

This is a read-only inspection of a specific object entity. It validates that the entity still exists, is an object, and is within the 24-tile command range, then returns its name (when available), position, distance, object parameters where available, and interaction metadata. Recognized doors, switches, and containers include their adapter/state information; unsupported objects are marked unsupported rather than guessed. A failed inspection returns a terminal `failed` result with a machine-readable error such as `object_not_found`, `target_is_not_object`, or `target_out_of_command_range`. Inspection itself never activates, opens, consumes, or otherwise mutates the object.

### Persistent agent memory

The controller can store compact task context in NPC `storage`, so it survives behavior updates and ordinary entity unload/reload cycles:

```lua
companionWorldRequest("memory_set_goal", { goal = { id = "gather_ore", phase = "collect" } })
companionWorldRequest("memory_set_fact", { key = "chest_123_seen", value = true, source = "observation", confidence = 1 })
companionWorldRequest("memory_clear_goal", {})
companionWorldRequest("memory_append_event", { kind = "item_collected", data = { name = "copperore", count = 12 } })
companionWorldRequest("memory_get", {})
companionWorldRequest("memory_forget_fact", { key = "chest_123_seen" })
```

Memory is bounded: at most 64 facts, 32 journal events (the observation returns the latest 16), keys up to 128 characters, and recursively sanitized values with bounded depth/size. `memory_set_goal` replaces the current goal; `memory_clear_goal` clears it; `memory_set_fact` replaces one keyed fact. Use `memory_forget_fact` to remove a fact. This is agent task memory, not a replacement for the existing companion relationship/player memory.

### `inspect_entity`

```lua
local result = companionWorldRequest("inspect_entity", { entityId = 12345 })
```

Read-only inspection of a nearby player, NPC, or monster. It returns position, distance, name, and available engine observations such as species, current/maximum health, aggression, damage team, held hand items, and companion-to-target damage eligibility. It rejects unsupported entity types and targets beyond 24 tiles.

### `interact_with_object`

```lua
companionWorldRequest("interact_with_object", { objectId = 12345, intent = "open" })
companionWorldRequest("interact_with_object", { objectId = 12346, intent = "set_state", state = true })
companionWorldRequest("interact_with_object", { objectId = 12346, intent = "toggle" })
```

This is a whitelist-based adapter, not a generic call to `onInteraction`. Implemented object types:

- Doors exposing the vanilla `hasCapability`, `openDoor`, and `closeDoor` contract. Intents: `open`, `close`, `toggle`. Locked doors are rejected.
- Vanilla wired switches identified from the object catalog by their exact script paths. Stateful switches use `state()`/`output(state)`; state-less persistent variants use the known toggle callback. Intents: `set_state` and `toggle`.
- Four vanilla momentary buttons (`smallwallbutton`, `tinywallbutton`, `foundrybutton`, `hylotlbutton`) use their explicit `onNpcPlay` callback. Intent: `press`.

Unknown objects and unsupported intents are rejected. The adapter returns the resulting state and whether it changed.

### `pickup_item`

```lua
companionWorldRequest("pickup_item", { dropId = 12345 })
```

Explicitly collects one item-drop entity by ID into the companion inventory. The adapter validates target type, existence, range, and likely inventory capacity before taking the drop. It preserves the complete descriptor/count; if inventory insertion unexpectedly fails after taking the drop, it attempts to respawn the original item at its previous position. This command is separate from the existing passive pickup system.

### `inspect_container`

```lua
companionWorldRequest("inspect_container", { objectId = 12345 })
```

Returns a bounded slot-by-slot inventory view for an object exposing the native container API. Slots are zero-based, matching Starbound's `containerItemAt`/`containerTakeAt` methods.

### `take_from_container`

```lua
companionWorldRequest("take_from_container", { objectId = 12345, slot = 0 })
```

Withdraws the complete stack from a zero-based container slot into the companion inventory. It checks the destination inventory first, then takes the item; if insertion unexpectedly fails, it attempts to restore the item to the source container. The result includes item name/count and source slot.

### `deposit_to_container`

```lua
companionWorldRequest("deposit_to_container", { objectId = 12345, inventorySlot = 1 })
```

Deposits one unit from a one-based companion inventory slot. The source inventory is decremented only after the container API confirms the addition. Repeating the action deposits additional units from a stack.

### `stop_action`

```lua
companionWorldRequest("stop_action", {})
```

Cancels the active action through its adapter.

## Entity message boundary

For player-side integration, the NPC registers these messages:

- `companionWorldObserve(options)`
- `companionWorldRequest(actionName, args)`
- `companionWorldPoll(actionId)`

They are restricted to a nearby player. An external AI bridge can use the same message contract after it has a trusted way to address the companion entity. Do not expose arbitrary Lua execution or raw engine function calls to the model.

## Current capability status

| Capability | Status |
|---|---|
| Observe nearby entities | Available |
| Observe nearby foreground/background tiles | Available when `world.radialTileQuery` exists |
| Inspect a tile | Available |
| Mine an assigned tile | Available when a usable mining tool is in inventory |
| Stop current action | Available |
| Inspect nearby objects | Available when `world.objectQuery` exists |
| Persistent goal/fact/event memory | Available; bounded and stored in NPC storage |
| Inspect a specific object | Available |
| Inspect nearby player/NPC/monster | Available; engine fields are best-effort |
| Open/close/toggle supported doors | Available through vanilla door capability methods |
| Set/toggle supported wired switches | Available through explicit switch adapter whitelist |
| Inspect container contents | Available for objects exposing container APIs |
| Withdraw a stack from a container | Available; full stack per slot |
| Deposit one item into a container | Available; one unit per request |
| Other object activation | Not exposed; unknown object scripts are never invoked arbitrarily |
| Automatic pickup | Existing passive system; independent from AI commands |
| Explicit pickup command | Available; item-drop ID, descriptor-preserving transfer, rollback attempt |
| General movement | Not exposed as an AI action yet; mining uses the vanilla behavior pathfinding adapter |
| Place/build tiles | Not implemented |
| Use arbitrary inventory items | Not implemented |

A capability must not be advertised as available until its adapter exists and returns meaningful results.

## Extension contract for future world interactions

New actions should follow the same lifecycle and must not be implemented as one-off autonomous scripts:

- `inspect_*`: read-only observation, no world mutation.
- `move_to_*`: request navigation to a validated destination; report reached/unreachable/interrupted.
- `interact_*`: identify target entity and interaction type; validate range and permissions; report the target response.
- `place_*`: validate item, placement position, collision/protection, then report placed/rejected and why.
- `use_item`: validate item and target, execute through the correct item adapter, report effect/result.

Every mutating action must have an ID, explicit lifecycle state, cancellation path, validation, and structured failure reason. Actions should be idempotent where practical, bounded in time/range, and interruptible by danger, player commands, or higher-priority needs. The AI decides *what/why*; the adapter decides *how safely* the game action is executed.

## v0.5.0 — autonomous resources and construction blueprints

### Autonomous ore gathering

The local Brain can select the internal intent gather_resource. The resource planner scans foreground ore tiles within 6 tiles and accepts only this exact vanilla-material whitelist:

copperore, silverore, goldore, platinumore, diamondore, uraniumore, titaniumore, durasteelore, aegisaltore, feroziumore, violiumore, solariumore, rubiumore.

A usable mining tool is required. The existing mining behavior tree executes the target and the Task Runtime records the target/result. Ordinary terrain, background materials, plants, objects, and unlisted modded materials are never selected. Manual mining remains the default owner and takes precedence over autonomous gathering.

### Construction blueprint actions

Blueprints are plans only; they do not place blocks.

#### build_plan_create

Arguments: name (optional string), steps (1–128 entries). Each step contains integer position [x, y], material (string), and optional layer (foreground/background).

Creates a persistent blueprint, rejects duplicate tile coordinates, validates that steps are within the current command range, and skips protected positions when the runtime exposes the protection API. The result contains the ordered steps and required material counts.

#### build_plan_status

Returns the active blueprint and its step progress. If no plan exists, plan is null.

#### build_plan_confirm_step

Argument: stepIndex (optional; defaults to the next step). The planner reads world.material itself and advances only when the actual tile material matches the planned material. A caller cannot claim success by supplying a material string.

#### build_plan_cancel

Argument: reason (optional string). Cancels and archives the active blueprint.

### Explicitly unavailable capabilities

place_tile, use_item, and craft remain false. The build planner does not mutate the world. Tile placement requires a later adapter that maps inventory item descriptors to material names, consumes items transactionally, validates collisions/protection/liquids, and confirms the resulting tile.



## v0.5.1 diagnostics and autonomous tool readiness

The local Sense/Brain diagnostic snapshot includes the resource scan reason, inspected foreground tile count, ore candidate count, mining-tool count, and selected mining tool. A missing tool is reported distinctly from an empty ore scan or unavailable tile API.

The companion may prioritize a real dropped miningtool/beamminingtool item when its own inventory has no usable mining tool. Acquisition still uses the existing bounded item-drop pickup and confirmation flow. No player inventory is read or modified.

The `observe` response also contains `resourceReadiness`:
- `scan`: latest bounded scan reason, number of inspected tiles, ore candidates, protected/cooling-down targets, selected ore and distance.
- `miningTool`: whether a usable mining tool exists, the count of mining tools in companion inventory, and the selected tool name when available.

`nearbyTiles` uses a bounded direct foreground/background material scan (maximum 64 returned tiles), matching the resource planner's tile-query method.


# AICompanion — External AI Controller Contract

## Status

The in-game adapter layer is present, but this package does **not** include an LLM connection, an external process bridge, or a finished autonomous planner. The purpose of this document is to make the remaining connection work explicit and prevent the model from depending on raw Starbound internals.

## Message transport

The NPC registers these message handlers:

- `companionWorldObserve(options)`
- `companionWorldRequest(actionName, args)`
- `companionWorldPoll(actionId)`

The handlers currently authorize a nearby player sender only (player entity within 16 tiles). A controller should therefore communicate through a trusted player-side bridge that can address the companion entity and forward structured requests. The external model must not be given arbitrary Lua execution or direct access to raw engine functions.

## Recommended control loop

1. Send `companionWorldObserve({ radius = 12, tileRadius = 5 })`.
2. Read `capabilities`; do not issue actions whose capability is false.
3. Compare the observation with the persistent `memory` goal/facts/events.
4. Choose one bounded action and submit `companionWorldRequest(name, args)`.
5. If the response is `running`, poll its `actionId` using `companionWorldPoll(actionId)`.
6. Interpret `completed`, `failed`, `cancelled`, or `rejected`; use the machine-readable error/result to revise the plan.
7. Persist important discoveries and progress through the `memory_*` actions.
8. Request a fresh observation after any meaningful world mutation.

Most world-interface actions complete synchronously. `mine_tile` is asynchronous and uses the existing mining behavior/pathfinding integration. The in-game Brain currently has a bounded `explore` intent, dispatched through a separate navigation behavior module and Starbound's native `moveToPosition` action. Automatic player-following is intentionally disabled; it may return later only as an explicit player-commanded group/exploration mode. These Brain intents are not external World API action names.

## Action schemas

| Action | Arguments | Result / behavior |
|---|---|---|
| `inspect_tile` | `position={x,y}`, optional `layer` | Material, empty/loaded, protected |
| `inspect_object` | `objectId` | Object identity, parameters, recognized adapters/state |
| `inspect_entity` | `entityId` | Nearby player/NPC/monster observations |
| `interact_with_object` | `objectId`, `intent` | Door `open/close/toggle`; switch `set_state/toggle`; momentary button `press` |
| `inspect_container` | `objectId` | Bounded zero-based container slot listing |
| `take_from_container` | `objectId`, zero-based `slot` | Transfers the full stack to companion inventory |
| `deposit_to_container` | `objectId`, one-based `inventorySlot` | Transfers one unit to the container |
| `pickup_item` | `dropId` | Transfers an item-drop entity into companion inventory |
| `mine_tile` | `position`, optional `layer` | Asynchronous assigned-tile mining |
| `stop_action` | none | Cancels current asynchronous action |
| `memory_get` | none | Returns current persistent goal/facts/recent events |
| `memory_set_goal` | `goal` | Replaces current goal |
| `memory_clear_goal` | none | Clears current goal |
| `memory_set_fact` | `key`, `value`, optional `source`, `confidence` | Stores/replaces one bounded fact |
| `memory_forget_fact` | `key` | Removes a fact |
| `memory_append_event` | `kind`, optional `data` | Appends to bounded event journal |

## Controller policy

- Prefer observation before action; revalidate targets through the action adapter because entities can disappear between cycles.
- Use object IDs only while they remain valid. Never infer that two objects with the same name are the same entity.
- Use explicit desired states (`open`, `close`, `set_state`) instead of repeated toggles when possible.
- Treat container slot indexes as zero-based and companion inventory indexes as one-based.
- Treat item descriptors as opaque except for documented fields (`name`, `count`, `parameters`). Preserve `parameters` when moving items.
- Do not interpret a successful API call as proof of an in-game effect until the next observation confirms it.
- Do not retry a failed mutating action blindly. Inspect the target and use its error/result first.
- Record discoveries with source/confidence so the model can distinguish observation from inference.
- Keep plans short and interruptible. The game adapter owns validation and execution; the AI owns intent and prioritization.

## Current gaps before a complete autonomous AI

1. In-game validation of the current interaction and inventory-transfer adapters.
2. Runtime validation and stronger cancellation for general navigation. The current `explore` adapter submits one bounded destination to the native behavior-tree pathfinder; cancellation is requested immediately but may wait for the current `moveToPosition` pass to return. Player-following is deliberately out of the autonomous idle loop.
3. Safe tile placement/building and construction-station workflows.
4. Item-use adapters (food, healing, tools, consumables) with effect/result reporting.
5. Native NPC-toy/play and lounge/rest task execution, not only read-only availability inspection.
6. A controller-side planner, perception/memory policy, and trusted player-side transport to an external model.
7. End-to-end tests in Starbound with real objects, containers, item drops, and mining targets.

This is a deliberately honest boundary: the game-facing action protocol and several core interactions are implemented, but it is not yet a finished autonomous player or an LLM-connected release.

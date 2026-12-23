# AICompanion — World Interaction Expansion (2026-11-10)

## Implemented

- Nearby object discovery and read-only inspection, including objectType/category/short description/tags and loungeable occupancy where the engine exposes them.
- Safe door adapter using the same `hasCapability`, `openDoor`, and `closeDoor` contract used by vanilla Starbound pathfinding. Supports open/close/toggle and rejects locked doors.
- Safe switch adapter for the vanilla wired-switch object names generated from exact object-catalog script paths. Stateful switches use `state()`/`output(state)`; persistent variants use their known toggle callback. Supports set_state/toggle.
- Momentary button adapter for the four vanilla momentary switch objects using their explicit `onNpcPlay` callback. Supports press.
- Container inspection through `containerSize` and `containerItemAt`, including bounded slot summaries and a dedicated `inspect_container` action.
- Container withdrawal through `containerTakeAt`, with inventory capacity preflight and a best-effort rollback if inventory insertion fails. Withdrawal moves the complete stack.
- Container deposit through `containerAddItems`, moving one item per request and decrementing the exact source inventory row only after confirmed success.
- Explicit pickup_item action for item-drop entities, preserving item descriptors/counts and attempting to respawn the original drop if inventory insertion fails.
- Read-only NPC-toy inspection exposes availability, influences, capacity, and precise stand position where the native `npcToy` API exists. It does not start the toy behavior.
- Entity inspection and richer nearby entity observations: species, health, aggression, damage team, held hand items, and companion damage eligibility when available.
- Persistent bounded agent memory: active goal, 64 keyed facts, and a 32-event journal in NPC storage.
- Machine-readable action results and errors; all object actions validate existence, type, and 24-tile range.

## Safety model

No generic `onInteraction` calls are made. Unknown objects remain inspectable but cannot be activated. Door and switch adapters are based on inspected vanilla scripts. Containers are only manipulated through the engine's container APIs.

## Compatibility

The latest stable `companion(3)(1).lua` is preserved as the base. This update changes only `companion_world.lua`, its mock tests, and documentation; existing equipment, combat, loot, pickup, and mining integration remains intact.

## Validation

Mock tests cover entity observations/inspection, object discovery/inspection, door open/close, switch state/toggle, container inspection/withdrawal/deposit, invalid targets, range checks, and unsupported intents. Mock tests are not an in-game Starbound test.

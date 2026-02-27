# Spider-Man Open-World Prototype

A single Roblox ServerScript that initializes a Spider-Man style open-world prototype.

## Setup

Place `SpiderManPrototype.server.lua` inside `ServerScriptService` in Roblox Studio.

## Features

### Procedural City Generation
- 10x10 grid of city blocks (100 blocks total)
- 1-4 randomly scaled buildings per block (50-300 studs tall)
- Concrete and Glass materials with muted color palette
- Uses `workspace:BulkMoveTo()` for performant batch placement

### Web Swing Mechanics (Client-Side)
- Press **E** or **Mouse1** to fire a web toward the nearest building
- Raycasts from the character toward camera look direction (biased upward)
- Creates a `RopeConstraint` between the player's hand and the hit point
- Applies `LinearVelocity` for forward + upward momentum
- Press again to release early with a momentum boost
- Auto-releases after 1.8 seconds with an upward boost

### Wall Running
- Detects vertical surfaces within 4 studs via per-frame raycasting
- When touching a wall mid-air, counteracts gravity to allow climbing
- Moving into the wall lets you climb; standing still slows descent

### Fast Travel
- Type `/subway <area>` in chat to teleport
- Areas are named A1 through J10 (column letter + row number)
- Example: `/subway a1`, `/subway e5`, `/subway j10`

## Architecture

All logic lives in one ServerScript. The client-side controller (swing + wall-run) is stored as a `[[long string]]` and injected as a `LocalScript` into each player's `PlayerGui` on join.

## Grid Layout

```
     1    2    3    4    5    6    7    8    9   10
A  [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ]
B  [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ]
C  [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ]
D  [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ]
E  [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ]
F  [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ]
G  [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ]
H  [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ]
I  [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ]
J  [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ] [  ]
```

Each block is 400 studs apart with 1-4 buildings randomly placed within.

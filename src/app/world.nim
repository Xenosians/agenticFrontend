## The Ludus floor (owner decisions of 18 November and 2 December): the barracks along the back
## wall (one cell per agent), every agent's station on a grid of tiles in roster order, the sand yard
## with its training posts at the front, and the aisles the owner's gladiator walks. Pure display
## state: nothing here is sent to the server or changes any agent.

import std/[deques, options, strutils, tables]

type
  Tile* = tuple[x, y: int]

  WorldDirection* = enum
    wdUp, wdDown, wdLeft, wdRight

  WorldStation* = object
    agent*: string
    tile*: Tile

  WorldFloor* = object
    width*, height*: int
    stations*: seq[WorldStation]

const
  stationPitch = 3  ## a station tile, then two aisle tiles, across and down
  margin = 1        ## a free aisle along the left wall
  barracksRows = 1  ## the barracks cells along the back wall: no aisle, no place for the owner
  postPitch = 3     ## in the sand yard a gap every third tile, posts and sparring sand between

proc worldFloor*(roster: seq[string], columns: int): WorldFloor =
  ## One station tile per agent in roster order, `columns` to a row, with aisles around each station,
  ## the barracks row at the back and the sand yard and front aisle at the front.
  let perRow = max(1, columns)
  for index, agent in roster:
    result.stations.add WorldStation(agent: agent,
      tile: (x: margin + (index mod perRow) * stationPitch,
             y: barracksRows + margin + (index div perRow) * stationPitch))
  let rows = max(1, (roster.len + perRow - 1) div perRow)
  # One free tile left of the first station and right of the last; two between stations.
  result.width = margin + (perRow - 1) * stationPitch + 1 + margin
  # Barracks, aisle, station rows (each with its two aisles), the yard, the front aisle.
  result.height = barracksRows + margin + rows * stationPitch + 2

proc yardRow*(floor: WorldFloor): int =
  ## The sand yard: the row just before the front aisle.
  floor.height - 2

proc yardFeature*(floor: WorldFloor, x: int): string =
  ## What stands on the yard's tile x: "" for a gap, "post", "sand" (where a pair spars) or the
  ## "well" at the far end. The 3D ludus (room3d_models.js) draws the same.
  if x < 0 or x >= floor.width or x mod postPitch == 0: ""
  elif x == floor.width - 1: "well"
  elif x mod postPitch == 1: "post"
  else: "sand"

proc inside(floor: WorldFloor, tile: Tile): bool =
  tile.x >= 0 and tile.y >= 0 and tile.x < floor.width and tile.y < floor.height

proc stationAt(floor: WorldFloor, tile: Tile): string =
  for station in floor.stations:
    if station.tile == tile: return station.agent

proc blocked*(floor: WorldFloor, tile: Tile): bool =
  ## Walls, the barracks, stations and the yard's posts block; every other tile is aisle.
  if not floor.inside(tile) or tile.y < barracksRows: return true
  if tile.y == floor.yardRow and tile.x mod postPitch != 0: return true
  floor.stationAt(tile).len > 0

proc ownerStart*(floor: WorldFloor): Tile =
  ## The front aisle, nearest the viewer, below the yard's gap nearest the middle.
  let middle = floor.width div 2
  var best = 0
  for x in countup(0, floor.width - 1, postPitch):
    if abs(x - middle) < abs(best - middle) or abs(x - middle) == abs(best - middle) and x > best: best = x
  (x: best, y: floor.height - 1)

proc moved(tile: Tile, direction: WorldDirection): Tile =
  case direction
  of wdUp: (x: tile.x, y: tile.y - 1)
  of wdDown: (x: tile.x, y: tile.y + 1)
  of wdLeft: (x: tile.x - 1, y: tile.y)
  of wdRight: (x: tile.x + 1, y: tile.y)

proc step*(floor: WorldFloor, tile: Tile, direction: WorldDirection): Tile =
  ## One tile in the direction, or the same tile when a station, post or wall is in the way.
  let next = moved(tile, direction)
  if floor.blocked(next): tile else: next

proc facing*(floor: WorldFloor, tile: Tile): string =
  ## The agent whose station is next to the tile (up, left, right or down), or "".
  for direction in WorldDirection:
    let agent = floor.stationAt(moved(tile, direction))
    if agent.len > 0: return agent

proc walkTo*(floor: WorldFloor, start, goal: Tile): seq[Tile] =
  ## The shortest path of free tiles from start to goal (start excluded), one tile per step.
  ## A station as the goal means "go to that agent": the walk ends on the nearest free tile beside it.
  ## No path, or a goal outside the floor or on a post or the barracks: an empty walk.
  if not floor.inside(goal) or floor.blocked(start): return @[]
  let stationAgent = floor.stationAt(goal)
  if stationAgent.len == 0 and floor.blocked(goal): return @[]
  proc arrived(tile: Tile): bool =
    if stationAgent.len > 0: floor.stationAt(tile).len == 0 and floor.facing(tile) == stationAgent and
                             abs(tile.x - goal.x) + abs(tile.y - goal.y) == 1
    else: tile == goal
  if arrived(start): return @[]
  var came = initTable[Tile, Tile]()
  var queue = initDeque[Tile]()
  queue.addLast start
  came[start] = start
  while queue.len > 0:
    let tile = queue.popFirst
    for direction in WorldDirection:
      let next = moved(tile, direction)
      if floor.blocked(next) or came.hasKey(next): continue
      came[next] = tile
      if arrived(next):
        var path = @[next]
        var back = tile
        while back != start:
          path.insert(back, 0)
          back = came[back]
        return path
      queue.addLast next

type
  WorldWalk* = object
    ## The owner's gladiator on the floor: where he stands, the tiles still to walk, and the agent
    ## whose card is open. Display state only.
    floor*: WorldFloor
    tile*: Tile
    path*: seq[Tile]
    card*: string

proc worldKeyDirection*(key: string): Option[WorldDirection] =
  ## Arrow keys and WASD (either case) move the owner; every other key is left alone.
  case key.toLowerAscii
  of "arrowup", "w": some(wdUp)
  of "arrowdown", "s": some(wdDown)
  of "arrowleft", "a": some(wdLeft)
  of "arrowright", "d": some(wdRight)
  else: none(WorldDirection)

proc newWorldWalk*(floor: WorldFloor): WorldWalk =
  WorldWalk(floor: floor, tile: ownerStart(floor))

proc walking*(walk: WorldWalk): bool = walk.path.len > 0

proc arrive(walk: var WorldWalk) =
  ## Standing beside a station opens its agent's card; walking away closes it.
  walk.card = walk.floor.facing(walk.tile)

proc press*(walk: var WorldWalk, direction: WorldDirection) =
  ## One tile in the direction (a key press); it stops any walk in progress.
  walk.path = @[]
  walk.tile = walk.floor.step(walk.tile, direction)
  walk.arrive()

proc goTo*(walk: var WorldWalk, goal: Tile) =
  ## Start walking to a tile or a station (a click); the walk advances one tile per step.
  walk.path = walk.floor.walkTo(walk.tile, goal)

proc advance*(walk: var WorldWalk): bool =
  ## One step of a walk: true while the owner moved, false once there is nothing left to walk.
  if walk.path.len == 0: return false
  walk.tile = walk.path[0]
  walk.path.delete(0)
  if walk.path.len == 0: walk.arrive()
  true

proc choose*(walk: var WorldWalk, agent: string) =
  ## Clicking an agent opens his card where the owner stands; an unknown agent closes it.
  walk.card = ""
  for station in walk.floor.stations:
    if station.agent == agent: walk.card = agent

proc reseat*(walk: var WorldWalk, floor: WorldFloor) =
  ## The roster changed: the new floor, and the owner back at the start if his tile is taken.
  walk.floor = floor
  walk.path = @[]
  if floor.blocked(walk.tile): walk.tile = ownerStart(floor)
  if walk.card.len > 0: walk.choose(walk.card)

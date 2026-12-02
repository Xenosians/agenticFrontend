import std/[options, unittest]
import ../src/app/world

## The Ludus floor (owner decisions of 18 November and 2 December): the barracks along the back wall,
## every agent's station on a grid of tiles in roster order, the sand yard with its training posts and
## the well at the front, and the aisles the owner walks. Display state only: nothing is sent.

suite "the world's floor":
  test "every agent has one station tile, in roster order, four to a row, behind the barracks aisle":
    let floor = worldFloor(@["hub", "networking-specialist", "proxmox-specialist"], columns = 4)
    check floor.stations.len == 3
    check floor.stations[0].agent == "hub"
    check floor.stations[0].tile == (x: 1, y: 2)
    check floor.stations[1].tile == (x: 4, y: 2)
    check floor.stations[2].tile == (x: 7, y: 2)
    # Barracks row, aisle, one station row with two aisles, the sand yard, the front aisle.
    check floor.width == 12 and floor.height == 7
    let wide = worldFloor(@["hub", "a", "b", "c", "d"], columns = 4)
    check wide.stations[4].tile == (x: 1, y: 5)
    check wide.height == 10

  test "the barracks row and the yard's posts, sparring sand and well are no place for the owner":
    let floor = worldFloor(@["hub", "networking-specialist", "proxmox-specialist"], columns = 3)
    check floor.width == 9 and floor.height == 7
    for x in 0 ..< floor.width:
      check blocked(floor, (x: x, y: 0))
    # The yard (one row before the front aisle): gaps at every third tile lead through it.
    check yardRow(floor) == 5
    for x in 0 ..< floor.width:
      check blocked(floor, (x: x, y: 5)) == (x mod 3 != 0)
    check not blocked(floor, (x: 4, y: 6))
    # What stands in the yard, as the 3D ludus draws it: posts, sparring sand, the well at the end.
    var features: seq[string]
    for x in 0 ..< floor.width: features.add yardFeature(floor, x)
    check features == @["", "post", "sand", "", "post", "sand", "", "post", "well"]

  test "the owner starts in the front aisle, on a free tile below a gap in the yard":
    for columns in 1 .. 4:
      let floor = worldFloor(@["hub", "proxmox-specialist"], columns = columns)
      let start = ownerStart(floor)
      check start.y == floor.height - 1
      check not blocked(floor, start)
      check not blocked(floor, (x: start.x, y: yardRow(floor)))

  test "the owner walks one tile per step and never through a station, the barracks or a wall":
    let floor = worldFloor(@["hub", "proxmox-specialist"], columns = 4)
    let start = ownerStart(floor)
    # The owner starts below the yard's gap nearest the middle: up leads through it; a post beside it blocks.
    check start == (x: 6, y: floor.height - 1)
    check step(floor, start, wdUp) == (x: start.x, y: start.y - 1)
    check step(floor, (x: start.x + 1, y: start.y), wdUp) == (x: start.x + 1, y: start.y)
    check step(floor, (x: 0, y: 1), wdLeft) == (x: 0, y: 1)
    check step(floor, (x: 0, y: 1), wdUp) == (x: 0, y: 1)
    check step(floor, (x: floor.width - 1, y: 1), wdRight) == (x: floor.width - 1, y: 1)
    # The tile in front of a station is free; the station itself is not.
    check step(floor, (x: 1, y: 3), wdUp) == (x: 1, y: 3)

  test "standing next to a station faces its agent; elsewhere nobody":
    let floor = worldFloor(@["hub", "proxmox-specialist"], columns = 4)
    check facing(floor, (x: 1, y: 3)) == "hub"
    check facing(floor, (x: 0, y: 2)) == "hub"
    check facing(floor, (x: 5, y: 2)) == "proxmox-specialist"
    check facing(floor, (x: 2, y: 4)) == ""

  test "a click on the floor walks a shortest free path there, around stations":
    let floor = worldFloor(@["hub", "proxmox-specialist"], columns = 4)
    let path = walkTo(floor, (x: 1, y: 4), (x: 1, y: 1))
    check path.len > 0
    check path[^1] == (x: 1, y: 1)
    for tile in path:
      check not blocked(floor, tile)
    var previous = (x: 1, y: 4)
    for tile in path:
      check abs(tile.x - previous.x) + abs(tile.y - previous.y) == 1
      previous = tile
    # Around the station at (1, 2): the straight line is blocked, so the path is longer than 3.
    check path.len > 3
    # A station tile itself is never a destination: the walk ends beside it, facing its agent.
    let toStation = walkTo(floor, (x: 1, y: 4), (x: 4, y: 2))
    check toStation.len > 0 and facing(floor, toStation[^1]) == "proxmox-specialist"
    check not blocked(floor, toStation[^1])
    # The barracks, a post and outside the floor: no walk.
    check walkTo(floor, (x: 1, y: 4), (x: 1, y: 0)).len == 0
    check walkTo(floor, (x: 1, y: 4), (x: 1, y: yardRow(floor))).len == 0
    check walkTo(floor, (x: 1, y: 4), (x: 50, y: 50)).len == 0
    # From the front aisle the owner reaches the stations through a gap in the yard.
    check walkTo(floor, ownerStart(floor), (x: 1, y: 3)).len > 0

suite "the world page's state":
  test "a key moves the owner one tile; arrows and WASD both work, other keys do nothing":
    check worldKeyDirection("ArrowUp") == some(wdUp)
    check worldKeyDirection("w") == some(wdUp)
    check worldKeyDirection("A") == some(wdLeft)
    check worldKeyDirection("ArrowRight") == some(wdRight)
    check worldKeyDirection("s") == some(wdDown)
    check worldKeyDirection("Enter").isNone
    check worldKeyDirection("x").isNone

  test "walking up to a station opens that agent's card; moving away closes it":
    var walk = newWorldWalk(worldFloor(@["hub", "proxmox-specialist"], columns = 4))
    check walk.tile == ownerStart(walk.floor)
    check walk.card == ""
    # From the front aisle through a gap in the yard, up the column left of the hub's station.
    walk.goTo((x: 0, y: 2))
    while walk.advance(): discard
    check walk.tile == (x: 0, y: 2)
    check walk.card == "hub"
    walk.press(wdDown)
    check walk.tile == (x: 0, y: 3)
    check walk.card == ""

  test "clicking a station walks there one tile per step and opens the card on arrival":
    var walk = newWorldWalk(worldFloor(@["hub", "proxmox-specialist"], columns = 4))
    walk.goTo((x: 4, y: 2))
    check walk.walking
    check walk.card == ""
    var steps = 0
    while walk.advance(): inc steps
    check steps > 1
    check not walk.walking
    check walk.card == "proxmox-specialist"
    check not blocked(walk.floor, walk.tile)

  test "a key press stops a walk in progress; a blocked press leaves the owner where he is":
    var walk = newWorldWalk(worldFloor(@["hub"], columns = 4))
    walk.goTo((x: 0, y: 1))
    discard walk.advance()
    let before = walk.tile
    walk.press(wdLeft)
    check not walk.walking
    check walk.tile == step(walk.floor, before, wdLeft)
    # Against the left wall another press leaves him where he is.
    for _ in 0 ..< walk.floor.width: walk.press(wdLeft)
    let atWall = walk.tile
    check atWall.x == 0 or blocked(walk.floor, (x: atWall.x - 1, y: atWall.y))
    walk.press(wdLeft)
    check walk.tile == atWall

  test "choosing an agent opens his card without moving; the floor follows a new roster":
    var walk = newWorldWalk(worldFloor(@["hub", "proxmox-specialist"], columns = 4))
    let start = walk.tile
    walk.choose("proxmox-specialist")
    check walk.card == "proxmox-specialist" and walk.tile == start
    walk.reseat(worldFloor(@["hub", "networking-specialist", "proxmox-specialist"], columns = 4))
    check walk.floor.stations.len == 3
    check not blocked(walk.floor, walk.tile)
    walk.choose("nobody")
    check walk.card == ""

## Where the run graph is drawn: one column in the order a request moves, the two side trips (a repair, your approval)
## beside it, and a lane for every edge that passes other nodes. Every edge runs down the page.
import std/[options, strutils]
import run_graph

type NodeBox* = object
  x*, y*, width*: int

const
  nodeHeight* = 44
  rowStep = 58
  margin = 4
  columnX = 58
  columnWidth = 150
  sideX = 222
  sideWidth = 102
  laneStep = 7
  corner = 5
  arrow = 6
  portOffset = 7  ## an edge in a lane arrives above a node's middle and leaves below it
  graphWidth* = 352
  graphHeight* = 2 * margin + rowStep * (runGraphNodes.len - 1) + nodeHeight
  sideNodes = ["repair", "approval"]

proc leftLane(place: int): int = columnX - 12 - (place - 1) * laneStep
proc rightLane(place: int): int = sideX + sideWidth + 10 + (place - 1) * laneStep

const
  lanes = [  ## the x each of these edges runs down at
    ("request", "selector", leftLane(1)), ("calculator", "router", leftLane(2)), ("request", "router", leftLane(3)),
    ("gateway", "synthesis", leftLane(1)), ("semantic_guard", "synthesis", leftLane(2)),
    ("specialist", "synthesis", leftLane(3)), ("target_resolution", "synthesis", leftLane(4)),
    ("router", "synthesis", leftLane(5)), ("router", "answer", leftLane(6)), ("calculator", "answer", leftLane(7)),
    # Right beside the column, so that the way an approved change takes never crosses itself.
    ("tool", "answer", columnX + columnWidth + 16),
    ("repair", "synthesis", rightLane(1)), ("approval", "answer", rightLane(2)), ("repair", "answer", rightLane(3))]

proc nodeBox*(node: string): NodeBox =
  ## An unknown node has no width.
  let row = runGraphNodes.find(node)
  if row < 0: return
  if node in sideNodes: NodeBox(x: sideX, y: margin + row * rowStep, width: sideWidth)
  else: NodeBox(x: columnX, y: margin + row * rowStep, width: columnWidth)

proc laneOf(edge: RunEdge): Option[int] =
  ## The x of the edge's lane; none for an edge that passes no other node.
  for (source, target, x) in lanes:
    if edge.source == source and edge.target == target: return some(x)
  let fromSide = edge.source in sideNodes
  if fromSide != (edge.target in sideNodes): return none(int)
  # Two nodes of one column: straight down, unless another node of that column is between them.
  for row in runGraphNodes.find(edge.source) + 1 ..< runGraphNodes.find(edge.target):
    if (runGraphNodes[row] in sideNodes) == fromSide:
      return some(if fromSide: rightLane(3) else: leftLane(7))

proc drawn(edge: RunEdge): bool =
  let source = nodeBox(edge.source)
  let target = nodeBox(edge.target)
  source.width > 0 and target.width > 0 and source.y < target.y

proc edgePath*(edge: RunEdge): string =
  ## The edge's line as SVG path data; empty for an edge that cannot be drawn.
  if not drawn(edge): return
  let source = nodeBox(edge.source)
  let target = nodeBox(edge.target)
  let lane = laneOf(edge)
  if lane.isSome:
    let x = lane.get
    let left = x < source.x
    let leave = source.y + nodeHeight div 2 + portOffset
    let arrive = target.y + nodeHeight div 2 - portOffset
    let turn = if left: corner else: -corner
    let start = if left: source.x else: source.x + source.width
    let finish = if left: target.x - arrow else: target.x + target.width + arrow
    return "M$1 $2H$3Q$4 $2 $4 $5V$6Q$4 $7 $3 $7H$8" % [$start, $leave, $(x + turn), $x, $(leave + corner),
      $(arrive - corner), $arrive, $finish]
  if source.x == target.x:
    let x = source.x + source.width div 2
    return "M$1 $2V$3" % [$x, $(source.y + nodeHeight), $(target.y - arrow)]
  if source.x < target.x:  # out to a side trip
    let x = target.x + target.width div 2
    let y = source.y + nodeHeight div 2
    return "M$1 $2H$3Q$4 $2 $4 $5V$6" % [$(source.x + source.width), $y, $(x - corner), $x, $(y + corner),
      $(target.y - arrow)]
  # and back from one
  let x = source.x + source.width div 2
  let y = target.y + nodeHeight div 2
  "M$1 $2V$3Q$1 $4 $5 $4H$6" % [$x, $(source.y + nodeHeight), $(y - corner), $y, $(x - corner),
    $(target.x + target.width + arrow)]

proc arrowPath*(edge: RunEdge): string =
  ## The edge's arrowhead, its tip on the node it leads to.
  if not drawn(edge): return
  let source = nodeBox(edge.source)
  let target = nodeBox(edge.target)
  let lane = laneOf(edge)
  if lane.isNone and source.x <= target.x:
    return "M$1 $2l-4 -7h8Z" % [$(target.x + target.width div 2), $target.y]
  let y = target.y + nodeHeight div 2 - (if lane.isNone: 0 else: portOffset)
  if lane.isSome and lane.get < target.x: "M$1 $2l-7 -4v8Z" % [$target.x, $y]
  else: "M$1 $2l7 -4v8Z" % [$(target.x + target.width), $y]

proc runLength*(steps: seq[RunStep], durationMs: float): float =
  ## The time the steps' bars are drawn against.
  result = durationMs
  for step in steps: result = max(result, step.startedMs + step.durationMs.get(0.0))

proc runBar*(step: RunStep, length: float): (float, float) =
  ## Where a step's bar starts and how wide it is, in percent. A step that has not ended reaches the end.
  if length <= 0: return (0.0, 0.0)
  let left = min(step.startedMs * 100 / length, 100.0)
  let width = if step.open: 100.0 else: step.durationMs.get(0.0) * 100 / length
  (left, min(width, 100.0 - left))

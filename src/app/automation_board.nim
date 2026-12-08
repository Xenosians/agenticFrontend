## The owner's Automation board (SRS 2.0 FR-141, slice 1): the server's answer read into plain rows, and the words the
## board shows. Pure: no network, no DOM (tests/test_automation_board.nim).
import std/[json, strutils, math]

type
  BoardEntry* = object
    ## One automatic action from the durable ledger, newest first.
    id*, at*, action*, subject*, reason*: string
    undoable*: bool

  BoardScheduled* = object
    ## One kind of work this machine runs: how often, and when next.
    kind*: string
    everySeconds*, dueInSeconds*: float

  BoardPause* = object
    paused*: bool
    by*, reason*, at*: string

  AutomationBoard* = object
    loaded*: bool
    pause*: BoardPause
    recent*: seq[BoardEntry]
    schedule*: seq[BoardScheduled]
    idleReady*: bool
    gpuActive*: bool
    gpuQueue*: int
    latestCycle*: string   ## the latest specialist cycle in words, or ""

proc str(node: JsonNode, key: string): string =
  if node != nil and node.kind == JObject and node.hasKey(key) and node[key].kind == JString: node[key].getStr
  else: ""

proc num(node: JsonNode, key: string): float =
  if node != nil and node.kind == JObject and node.hasKey(key):
    case node[key].kind
    of JInt: return float(node[key].getInt)
    of JFloat: return node[key].getFloat
    else: discard
  0.0

proc flag(node: JsonNode, key: string): bool =
  node != nil and node.kind == JObject and node.hasKey(key) and node[key].kind == JBool and node[key].getBool

proc parsePause*(node: JsonNode): BoardPause =
  ## The server sends null (not paused) or the pause record.
  if node == nil or node.kind != JObject: return BoardPause()
  BoardPause(paused: true, by: str(node, "by"), reason: str(node, "reason"), at: str(node, "at"))

proc parseAutomationBoard*(data: JsonNode): AutomationBoard =
  ## Rows the server sends in an unknown shape are left out; an answer that is not an object is an error.
  if data == nil or data.kind != JObject:
    raise newException(ValueError, "The automation board answer is unreadable.")
  result.loaded = true
  if data.hasKey("paused"): result.pause = parsePause(data["paused"])
  if data.hasKey("recent") and data["recent"].kind == JArray:
    for row in data["recent"]:
      if row.kind != JObject or str(row, "id").len == 0 or str(row, "action").len == 0: continue
      result.recent.add BoardEntry(id: str(row, "id"), at: str(row, "at"), action: str(row, "action"),
                                   subject: str(row, "subject"), reason: str(row, "reason"),
                                   undoable: flag(row, "undoable"))
  if data.hasKey("schedule") and data["schedule"].kind == JArray:
    for row in data["schedule"]:
      if row.kind != JObject or str(row, "kind").len == 0: continue
      result.schedule.add BoardScheduled(kind: str(row, "kind"), everySeconds: num(row, "every_seconds"),
                                         dueInSeconds: num(row, "due_in_seconds"))
  result.idleReady = flag(data, "idle_ready")
  if data.hasKey("gpu") and data["gpu"].kind == JObject:
    result.gpuActive = flag(data["gpu"], "active")
    result.gpuQueue = int(num(data["gpu"], "queue_depth"))
  if data.hasKey("latest_specialist_cycle") and data["latest_specialist_cycle"].kind == JObject:
    let cycle = data["latest_specialist_cycle"]
    let who = str(cycle, "specialist")
    let outcome = str(cycle, "outcome")
    if who.len > 0 and outcome.len > 0:
      result.latestCycle = who & ": " & outcome.replace("_", " ")

proc kindLabel*(kind: string): string =
  ## Each kind of work in plain words.
  case kind
  of "crawl": "Read the permitted sites"
  of "ci": "CI on new commits"
  of "lab_scan": "Lab scan"
  of "self_learning": "Self-learning"
  of "repository_docs": "Repository docs"
  of "qa": "QA requests"
  of "model_store_sync": "Model store sync"
  else: kind.replace("_", " ").capitalizeAscii

proc actionLabel*(action: string): string =
  ## A ledger action in plain words; an action this build does not know keeps its own name.
  case action
  of "specialist_promoted": "Specialist promoted"
  of "training_dispatched": "Training sent to a worker"
  of "lab_vm_started": "Lab VM started"
  of "lab_vm_stopped": "Lab VM stopped"
  of "lab_vm_yielded": "VM paused for room"
  of "lab_vm_restored": "VM restored"
  of "lab_scan_done": "Lab scan finished"
  of "lab_scan_waiting": "Lab scan waiting"
  of "lab_scan_error": "Lab scan failed"
  of "lab_scan_skipped": "Lab scan skipped"
  of "lab_scan_deferred": "Lab scan moved to the next CI run"
  of "ci_passed": "CI passed"
  of "ci_failed": "CI failed"
  of "ci_error": "CI could not run"
  of "ci_waiting": "CI waiting"
  of "automation_paused": "Automation paused"
  of "automation_resumed": "Automation resumed"
  of "action_undone": "Action undone"
  else: action.replace("_", " ").capitalizeAscii

proc durationLabel*(seconds: float): string =
  ## "now", "in 4 min", "in 2 h 5 min", "in 3 d": rounded up so "now" is only what is due.
  if seconds <= 0.5: return "now"
  let minutes = int(ceil(seconds / 60.0))
  if minutes < 60: return "in " & $minutes & " min"
  let hours = minutes div 60
  let rest = minutes mod 60
  if hours < 48: return "in " & $hours & " h" & (if rest > 0: " " & $rest & " min" else: "")
  "in " & $(hours div 24) & " d"

proc everyLabel*(seconds: float): string =
  ## "every 20 min", "every 8 h", "every day".
  let minutes = int(round(seconds / 60.0))
  if minutes < 60: return "every " & $max(minutes, 1) & " min"
  if minutes mod 1440 == 0: return (if minutes == 1440: "every day" else: "every " & $(minutes div 1440) & " days")
  if minutes mod 60 == 0: return "every " & $(minutes div 60) & " h"
  "every " & $(minutes div 60) & " h " & $(minutes mod 60) & " min"

proc undoRefusalLabel*(reason: string): string =
  case reason
  of "not_found": "That action is no longer in the record."
  of "no_undo": "That action has no undo."
  of "already_undone": "That action was already undone."
  of "not_serving": "A later change replaced it; undo the later one first."
  else: "The undo was refused."

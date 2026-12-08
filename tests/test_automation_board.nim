import std/[json, unittest]
import ../src/app/automation_board

# The board as the AI sends it through Phoenix (api/automation.py automation_board).
let answer = %*{
  "owner": true,
  "paused": nil,
  "recent": [
    {"id": "ab12cd34ef56", "at": "2026-12-08T03:41:02Z", "action": "specialist_promoted",
     "subject": "cli-specialist", "reason": "held-out 8/8, serving 7/8", "details": {}, "undoable": true},
    {"id": "0123456789ab", "at": "2026-12-08T02:34:07Z", "action": "lab_vm_stopped",
     "subject": "102 janus-ci-build", "reason": "CI finished", "details": {}, "undoable": false},
    {"id": "", "action": "missing id"},
    "not a row"],
  "schedule": [
    {"kind": "model_store_sync", "every_seconds": 900.0, "due_in_seconds": 0.0},
    {"kind": "ci", "every_seconds": 3600.0, "due_in_seconds": 1500.4},
    {"kind": "lab_scan", "every_seconds": 28800.0, "due_in_seconds": 26000.0},
    {"kind": "", "every_seconds": 1.0}],
  "idle_ready": true,
  "gpu": {"active": false, "queue_depth": 0},
  "latest_specialist_cycle": {"specialist": "cli", "outcome": "waiting_for_agent"}}

suite "automation board":
  test "the board's rows are read; rows in an unknown shape are left out":
    let board = parseAutomationBoard(answer)
    check board.loaded and not board.pause.paused
    check board.recent.len == 2
    check board.recent[0].id == "ab12cd34ef56" and board.recent[0].undoable
    check not board.recent[1].undoable
    check board.schedule.len == 3 and board.schedule[1].kind == "ci"
    check board.idleReady and not board.gpuActive and board.gpuQueue == 0
    check board.latestCycle == "cli: waiting for agent"

  test "a pause is read with who, why and when; an unreadable answer is an error":
    var paused = answer.copy
    paused["paused"] = %*{"by": "owner-1", "reason": "Travelling", "at": "2026-12-08T04:00:00Z"}
    let board = parseAutomationBoard(paused)
    check board.pause.paused and board.pause.reason == "Travelling" and board.pause.at == "2026-12-08T04:00:00Z"
    expect ValueError:
      discard parseAutomationBoard(newJArray())
    expect ValueError:
      discard parseAutomationBoard(nil)

  test "times read as people say them":
    check durationLabel(0.0) == "now"
    check durationLabel(1500.4) == "in 26 min"
    check durationLabel(3600.0) == "in 1 h"
    check durationLabel(26000.0) == "in 7 h 14 min"
    check durationLabel(3.0 * 86400.0) == "in 3 d"
    check everyLabel(900.0) == "every 15 min"
    check everyLabel(28800.0) == "every 8 h"
    check everyLabel(86400.0) == "every day"
    check everyLabel(5400.0) == "every 1 h 30 min"

  test "work, actions and undo refusals have plain names":
    check kindLabel("model_store_sync") == "Model store sync"
    check kindLabel("something_new") == "Something new"
    check actionLabel("specialist_promoted") == "Specialist promoted"
    check actionLabel("lab_scan_deferred") == "Lab scan moved to the next CI run"
    check actionLabel("brand_new_action") == "Brand new action"
    check undoRefusalLabel("already_undone") == "That action was already undone."
    check undoRefusalLabel("other") == "The undo was refused."

## The owner's Automation board (SRS 2.0 FR-141, slice 1) on the Automation page: what Janus did on its own, what it
## runs next, and pause, resume and undo. Shown only to the machine owner; another account sees one line saying so.
include karax/prelude
import std/[strutils]
import ../app/types
import ../app/automation_board
import ../app/automation_board_bridge

proc renderPauseControls(state: AppState): VNode =
  let board = state.automationBoard
  result = buildHtml(tdiv(class = "automation-board-pause")):
    if board.pause.paused:
      p(class = "operation-note", role = "status"):
        text "Paused" & (if board.pause.at.len > 0: " since " & board.pause.at else: "") &
          (if board.pause.reason.len > 0: ": " & board.pause.reason else: "") &
          ". Canary rollbacks still run."
      button(class = "secondary-action", disabled = boardBusy(state)):
        text (if state.automationBoardSending: "Resuming…" else: "Resume automatic actions")
        proc onclick(event: Event, n: VNode) = discard resumeAutomationFromBoard(state)
    else:
      label(class = "review-label", `for` = "automationPauseReason"): text "Pause every automatic action"
      tdiv(class = "automation-board-pause-row"):
        input(id = "automationPauseReason", class = "workflow-name", value = cstring(state.automationPauseReason),
              maxlength = "300", placeholder = "Why (required)", disabled = boardBusy(state)):
          proc oninput(event: Event, n: VNode) = state.automationPauseReason = $n.value
        button(class = "secondary-action",
               disabled = boardBusy(state) or state.automationPauseReason.strip.len == 0):
          text (if state.automationBoardSending: "Pausing…" else: "Pause")
          proc onclick(event: Event, n: VNode) = discard pauseAutomationFromBoard(state)

proc renderSchedule(state: AppState): VNode =
  let board = state.automationBoard
  result = buildHtml(section(class = "automation-board-section", `aria-label` = "What runs next")):
    h4(class = "automation-board-heading"): text "What runs next"
    if board.schedule.len == 0:
      p(class = "operation-note"): text "This machine runs no automatic work."
    else:
      table(class = "automation-board-table"):
        thead:
          tr:
            th(scope = "col"): text "Work"
            th(scope = "col"): text "Next"
            th(scope = "col"): text "Rhythm"
        tbody:
          for row in board.schedule:
            tr(`data-kind` = cstring(row.kind)):
              td: text kindLabel(row.kind)
              td: text (if board.pause.paused: "paused" else: durationLabel(row.dueInSeconds))
              td: text everyLabel(row.everySeconds)
    p(class = "operation-note"):
      text (if board.idleReady: "The machine is idle: work may start." else: "Waiting for the machine to be idle.") &
        (if board.gpuActive: " The GPU is busy" & (if board.gpuQueue > 0: " (" & $board.gpuQueue & " waiting)." else: ".")
         else: "")
      if board.latestCycle.len > 0:
        text " Latest specialist training: " & board.latestCycle & "."

proc renderEntry(state: AppState, entry: BoardEntry): VNode =
  ## Its own proc so each row's Undo closes over that row's id (a loop variable would be the last row's).
  let id = entry.id
  result = buildHtml(li(class = "automation-board-entry", `data-action` = cstring(entry.action),
                        `data-id` = cstring(id))):
    tdiv(class = "automation-board-entry-text"):
      strong: text actionLabel(entry.action)
      span: text " · " & entry.subject
      if entry.reason.len > 0:
        small(class = "automation-board-reason"): text entry.reason
    tdiv(class = "automation-board-entry-side"):
      time(class = "automation-board-at"): text entry.at.replace("T", " ").replace("Z", " UTC")
      if entry.undoable:
        button(class = "secondary-action", disabled = boardBusy(state),
               `aria-label` = cstring("Undo " & actionLabel(entry.action) & " " & entry.subject)):
          text "Undo"
          proc onclick(event: Event, n: VNode) = discard undoFromBoard(state, id)

proc renderLedger(state: AppState): VNode =
  let board = state.automationBoard
  result = buildHtml(section(class = "automation-board-section", `aria-label` = "What Janus did on its own")):
    h4(class = "automation-board-heading"): text "What Janus did on its own"
    if board.recent.len == 0:
      p(class = "operation-note"): text "Nothing yet."
    else:
      ul(class = "automation-board-ledger"):
        for entry in board.recent:
          renderEntry(state, entry)

proc renderAutomationBoard*(state: AppState): VNode =
  result = buildHtml(section(class = "automation-board", `aria-label` = "Automation board")):
    tdiv(class = "automation-board-header"):
      h3(class = "automation-board-title"): text "Automation board"
      button(class = "secondary-action", disabled = boardBusy(state)):
        text (if state.automationBoardBusy: "Reading…" else: "Refresh board")
        proc onclick(event: Event, n: VNode) = discard refreshAutomationBoard(state)
    if state.automationBoardOwnerOnly:
      p(class = "operation-note", role = "status"):
        text "The automation board belongs to this machine's owner account."
    else:
      if state.automationBoardError.len > 0:
        p(class = "operation-error", role = "alert"): text state.automationBoardError
      if state.automationBoardNotice.len > 0:
        p(class = "operation-note", role = "status"): text state.automationBoardNotice
      if not state.automationBoard.loaded:
        p(class = "operation-note", role = "status"):
          text (if state.automationBoardBusy: "Reading the board…" else: "The board has not been read yet.")
      else:
        renderPauseControls(state)
        renderSchedule(state)
        renderLedger(state)

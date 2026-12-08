## Loads the owner's Automation board (FR-141) and sends pause, resume and undo. Every answer is bound to the request
## that asked for it (a stale one is dropped). A change is sent once; its result is read back from the board, and a
## change whose answer is lost is never resent: the board says so and shows what the server holds.
include karax/prelude
import std/[asyncjs, json, strutils]
import ../api/automation_board as boardApi
import ../api/http_call
import automation_board
import types
import request_context

proc boardBusy*(state: AppState): bool =
  state.automationBoardBusy or state.automationBoardSending

proc ownerOnly(state: AppState, error: ref AutomationBoardError): bool =
  if error.status == 403 and error.code == "automation_owner_only":
    state.automationBoardOwnerOnly = true
    state.automationBoard = AutomationBoard()
    return true

proc readBoard(state: AppState, keepMessages: bool) {.async.} =
  ## ``keepMessages``: a read-back after a change keeps that change's notice or error beside what the server holds.
  if not state.auth.authenticated or state.automationBoardBusy: return
  let request = beginAutomationBoardRequest(state)
  state.automationBoardBusy = true
  if not keepMessages:
    state.automationBoardError = ""
    state.automationBoardNotice = ""
  redraw(kxi)
  try:
    let board = parseAutomationBoard(await boardApi.fetchAutomationBoard())
    if not matchesAutomationBoardRequest(state, request): return
    state.automationBoard = board
    state.automationBoardOwnerOnly = false
  except AutomationBoardError as exc:
    if matchesAutomationBoardRequest(state, request) and not ownerOnly(state, exc):
      state.automationBoardError = "The automation board could not be read (HTTP " & $exc.status & ")."
  except CatchableError as exc:
    if matchesAutomationBoardRequest(state, request): state.automationBoardError = exc.msg
  finally:
    if matchesAutomationBoardRequest(state, request): state.automationBoardBusy = false
    redraw(kxi)

proc refreshAutomationBoard*(state: AppState) {.async.} =
  await readBoard(state, keepMessages = false)

proc sendAutomationChange(state: AppState, what: string,
                          send: proc(): Future[JsonNode]) {.async.} =
  if not state.auth.authenticated or boardBusy(state): return
  let request = beginAutomationBoardRequest(state)
  state.automationBoardSending = true
  state.automationBoardError = ""
  state.automationBoardNotice = ""
  redraw(kxi)
  var readBack = true
  try:
    discard await send()
    if not matchesAutomationBoardRequest(state, request): return
    state.automationBoardNotice = what & "."
  except AutomationBoardError as exc:
    if not matchesAutomationBoardRequest(state, request): return
    if ownerOnly(state, exc):
      readBack = false
    elif exc.code == "automation_undo_refused":
      state.automationBoardError = undoRefusalLabel(exc.reason)
    elif exc.status == 422:
      state.automationBoardError = "The request was not accepted. Check the reason and try again."
      readBack = false
    else:
      state.automationBoardError = what & " is unconfirmed (HTTP " & $exc.status & "). The board below shows " &
        "what the server holds now; nothing is sent again."
  except BackendUnreachable:
    if matchesAutomationBoardRequest(state, request):
      state.automationBoardError = what & " is unconfirmed: the server did not answer. The board below shows " &
        "what it holds now; nothing is sent again."
  except CatchableError as exc:
    if matchesAutomationBoardRequest(state, request): state.automationBoardError = exc.msg
  finally:
    if matchesAutomationBoardRequest(state, request):
      state.automationBoardSending = false
  if readBack and matchesAccount(state, request.account):
    await readBoard(state, keepMessages = true)
  else:
    redraw(kxi)

proc pauseAutomationFromBoard*(state: AppState) {.async.} =
  let reason = state.automationPauseReason.strip
  if reason.len == 0 or reason.len > 300:
    state.automationBoardError = "Say why you pause (up to 300 characters)."
    redraw(kxi)
    return
  let csrf = state.auth.csrfToken
  await sendAutomationChange(state, "Automatic actions paused",
    proc(): Future[JsonNode] = boardApi.pauseAutomation(reason, csrf))
  if state.automationBoard.pause.paused: state.automationPauseReason = ""

proc resumeAutomationFromBoard*(state: AppState) {.async.} =
  let csrf = state.auth.csrfToken
  await sendAutomationChange(state, "Automatic actions resumed",
    proc(): Future[JsonNode] = boardApi.resumeAutomation(csrf))

proc undoFromBoard*(state: AppState, actionId: string) {.async.} =
  let csrf = state.auth.csrfToken
  await sendAutomationChange(state, "Action undone",
    proc(): Future[JsonNode] = boardApi.undoAutomaticAction(actionId, csrf))

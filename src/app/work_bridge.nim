## Loads the Tasks list (Jira tickets) and the IT asset inventory, and starts "Work on it" for one ticket
## (owner decisions 4 Dec 2026). Both reads are read-only; a reply after sign-out or a newer read is dropped.
##
## "Work on it": a new chat opens with the ticket's request in the composer, so the owner sees exactly what Janus
## is asked and sends it. Janus then reads the ticket and its comments, states in one line what it will do and asks
## "Do it?"; every change still goes through the usual approval, and moving the ticket to Done needs approval too.
include karax/prelude
import std/[asyncjs, jsfetch, json]
from std/httpcore import HttpGet
import types
import state
import auth_bridge
import ../api/http_call
import ../api/work_overview
import ../config/runtime_config

var ticketEpoch, assetEpoch: int

proc readOverview(path: string): Future[JsonNode] {.async.} =
  let options = newFetchOptions(metod = HttpGet, mode = fmCors, credentials = fcInclude)
  let response = await sendRequest(frontendConfig.backendBaseUrl & path, options)
  if not response.ok:
    var code = ""
    try:
      let body = decodeJson(response.body)
      if body.kind == JObject and body.hasKey("error") and body["error"].kind == JString:
        code = body["error"].getStr
    except CatchableError:
      discard
    raise newException(ValueError, overviewFailure(code))
  return decodeJson(response.body)

proc refreshTicketQueue*(state: AppState) {.async.} =
  if not state.auth.authenticated: return
  inc ticketEpoch
  let epoch = ticketEpoch
  let session = state.auth.sessionId
  state.ticketQueueBusy = true
  state.ticketQueueError = ""
  redraw(kxi)
  try:
    let body = await readOverview("/api/v1/tickets/overview" &
      ticketQueueQuery(state.ticketStatusFilter, state.ticketProjectFilter))
    if epoch != ticketEpoch or state.auth.sessionId != session: return
    state.ticketQueue = parseTicketQueue(body)
    state.ticketQueueLoaded = true
  except CatchableError as exc:
    if epoch == ticketEpoch and state.auth.sessionId == session: state.ticketQueueError = exc.msg
  finally:
    if epoch == ticketEpoch and state.auth.sessionId == session: state.ticketQueueBusy = false
    redraw(kxi)

proc refreshAssetInventory*(state: AppState) {.async.} =
  if not state.auth.authenticated: return
  inc assetEpoch
  let epoch = assetEpoch
  let session = state.auth.sessionId
  state.assetInventoryBusy = true
  state.assetInventoryError = ""
  redraw(kxi)
  try:
    let body = await readOverview("/api/v1/assets/overview" &
      assetInventoryQuery(state.assetTextFilter, state.assetStatusFilter))
    if epoch != assetEpoch or state.auth.sessionId != session: return
    state.assetInventory = parseAssetInventory(body)
    state.assetInventoryLoaded = true
  except CatchableError as exc:
    if epoch == assetEpoch and state.auth.sessionId == session: state.assetInventoryError = exc.msg
  finally:
    if epoch == assetEpoch and state.auth.sessionId == session: state.assetInventoryBusy = false
    redraw(kxi)

proc openTasks*(state: AppState) =
  setActiveView(state, viewTasks)
  if not state.ticketQueueBusy: discard refreshTicketQueue(state)

proc workOnTicketPrompt*(key: string): string =
  ## The request "Work on it" puts in the composer (owner decision 4 Dec 2026, verbatim plan).
  "Work on Jira ticket " & key & ": read the ticket and its comments, tell me in one line what you will " &
    "do and ask me \"Do it?\" before changing anything. When I say yes, do it with the usual approvals, " &
    "then comment the result on " & key & ". Ask me before moving it to Done."

proc workOnTicket*(state: AppState, key: string) {.async.} =
  ## A new chat with the ticket's request ready to send; nothing is sent until the owner presses Send.
  if not state.auth.authenticated or key.len == 0: return
  await createNewChat(state)
  if state.activeView == viewChat:
    state.composerDraft = workOnTicketPrompt(key)
    redraw(kxi)

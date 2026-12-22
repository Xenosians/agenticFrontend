## Loads the Tasks list (Jira tickets) and the IT asset inventory, and starts "Work on it" for one ticket
## (owner decisions 4 Dec 2026). Both reads are read-only; a reply after sign-out or a newer read is dropped.
##
## "Work on it" (owner decision 4 Dec 2026: "Janus shows the plan and the exact request it will run; a 'Do it'
## button sends that request (editable first), then the usual approvals"): Janus reads the ticket and its comments
## in trusted code and drafts a one-line plan and the request. Nothing is sent until the owner presses "Do it"; then
## a new chat sends the (possibly edited) request, and every change in it still needs the usual approval.
include karax/prelude
import std/[asyncjs, jsfetch, json, strutils]
from std/httpcore import HttpGet
import types
import state
import auth_bridge
import backend_bridge
import ../api/http_call
import ../api/work_overview
import ../config/runtime_config
import run_graph

var ticketEpoch, assetEpoch, planEpoch: int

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

var runGraphEpoch: int

proc toggleRunGraph*(state: AppState, jobId: string) {.async.} =
  ## Show (or hide) the recorded steps of one job: which node ran, what it decided and why, its tokens and time.
  ## Read-only; a reply after sign-out, another job's toggle or a newer read is dropped.
  if not state.auth.authenticated or not isJobId(jobId): return
  inc runGraphEpoch
  if state.runGraphJob == jobId:
    state.runGraphJob = ""
    state.runGraph = RunGraphRead()
    state.runGraphError = ""
    state.runGraphBusy = false
    redraw(kxi)
    return
  let epoch = runGraphEpoch
  let session = state.auth.sessionId
  state.runGraphJob = jobId
  state.runGraph = RunGraphRead()
  state.runGraphError = ""
  state.runGraphBusy = true
  redraw(kxi)
  try:
    let options = newFetchOptions(metod = HttpGet, mode = fmCors, credentials = fcInclude)
    let response = await sendRequest(frontendConfig.backendBaseUrl & "/api/v1/run-graph/traces?job_id=" & jobId,
                                     options)
    if epoch != runGraphEpoch or state.auth.sessionId != session: return
    if not response.ok:
      raise newException(ValueError, "The recorded steps are not available right now.")
    state.runGraph = parseRunGraph(decodeJson(response.body))
  except CatchableError as exc:
    if epoch == runGraphEpoch and state.auth.sessionId == session: state.runGraphError = exc.msg
  finally:
    if epoch == runGraphEpoch and state.auth.sessionId == session: state.runGraphBusy = false
    redraw(kxi)

proc workOnTicket*(state: AppState, key: string) {.async.} =
  ## Ask Janus for its plan for one ticket; nothing is sent or opened until the owner presses "Do it".
  if not state.auth.authenticated or key.len == 0: return
  inc planEpoch
  let epoch = planEpoch
  let session = state.auth.sessionId
  state.workPlanKey = key
  state.workPlan = WorkPlan()
  state.workPlanRequest = ""
  state.workPlanError = ""
  state.workPlanBusy = true
  redraw(kxi)
  try:
    let options = newFetchOptions(metod = HttpGet, mode = fmCors, credentials = fcInclude)
    let response = await sendRequest(frontendConfig.backendBaseUrl & "/api/v1/tickets/" & key & "/work-plan",
                                     options)
    if epoch != planEpoch or state.auth.sessionId != session: return
    if not response.ok:
      var code = ""
      try:
        let body = decodeJson(response.body)
        if body.kind == JObject and body.hasKey("error") and body["error"].kind == JString:
          code = body["error"].getStr
      except CatchableError:
        discard
      raise newException(ValueError, workPlanFailure(code))
    let plan = parseWorkPlan(decodeJson(response.body))
    if plan.key != key: raise newException(ValueError, workPlanFailure(""))
    state.workPlan = plan
    state.workPlanRequest = plan.request
  except CatchableError as exc:
    if epoch == planEpoch and state.auth.sessionId == session: state.workPlanError = exc.msg
  finally:
    if epoch == planEpoch and state.auth.sessionId == session: state.workPlanBusy = false
    redraw(kxi)

proc closeWorkPlan*(state: AppState) =
  inc planEpoch
  state.workPlanKey = ""
  state.workPlan = WorkPlan()
  state.workPlanRequest = ""
  state.workPlanError = ""
  state.workPlanBusy = false

proc doWorkPlan*(state: AppState) {.async.} =
  ## "Do it": a new chat sends the request exactly as shown (after the owner's edits); approvals follow as usual.
  let request = state.workPlanRequest.strip()
  if not state.auth.authenticated or request.len == 0 or state.workPlanBusy: return
  # Like the composer: one job at a time; the plan stays open so nothing typed is lost.
  if state.run.active and state.run.status in ["submitting", "submission_unknown", "restoring", "pending",
                                               "processing", "waiting_approval", "approving", "rejecting"]:
    showToast(state, "Finish the current job before starting another.")
    redraw(kxi)
    return
  await createNewChat(state)
  if state.activeView != viewChat or state.currentChatId.len == 0: return
  closeWorkPlan(state)
  await submitBackendJob(state, request)


proc createTicketChat*(state: AppState) {.async.} =
  ## Start the existing chat-based, approval-gated Jira create flow from the ticket dashboard.
  if not state.auth.authenticated: return
  let currentDraft = state.composerDraft
  if currentDraft.strip().len > 0 and state.currentChatId.len > 0:
    state.activeView = viewChat
    showToast(state, "Your draft was kept. Send it or clear it before starting another ticket request.")
    redraw(kxi)
    return
  await createNewChat(state)
  if state.activeView != viewChat or state.currentChatId.len == 0: return
  state.composerDraft = (if currentDraft.strip().len > 0: currentDraft else: "Create a Jira ticket")
  redraw(kxi)

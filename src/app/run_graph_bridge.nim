## Loads the Run graph dashboard: the newest runs, every way a run can go, and one request's OpenTelemetry download.
## Every read is the signed-in account's own and changes nothing; a reply after sign-out or a newer read is dropped.
include karax/prelude
import std/[asyncjs, jsfetch, json]
from std/httpcore import HttpGet
import types
import state
import request_context
import browser
import run_graph
import ../api/http_call
import ../config/runtime_config

const
  shownRuns = 20
  followMs = 3000  ## A request that is still running is read again this often while the dashboard is on screen.

var following = false

proc later(callback: proc(), milliseconds: int) {.importjs: "setTimeout(#, #)".}
proc pageVisible(): bool {.importjs: "(document.visibilityState !== 'hidden')".}

proc getRunGraph(path: string): Future[HttpReply] =
  sendRequest(frontendConfig.backendBaseUrl & "/api/v1/run-graph" & path,
              newFetchOptions(metod = HttpGet, mode = fmCors, credentials = fcInclude))

proc refreshRuns*(state: AppState, quiet = false) {.async.}

proc follow(state: AppState) =
  var running = false
  for trace in state.runGraphPage.runs.traces: running = running or runState(trace) == rnRunning
  if not running or following: return
  following = true
  later(proc() =
    following = false
    if not state.auth.authenticated or state.activeView != viewRunGraph: return
    if pageVisible(): discard refreshRuns(state, quiet = true)
    else: follow(state), followMs)

proc refreshRuns*(state: AppState, quiet = false) {.async.} =
  ## Read the newest runs. A quiet read (following a running request) does not touch the Refresh button.
  if not state.auth.authenticated or state.runGraphPage.loading: return
  inc state.runGraphEpoch
  let account = accountContext(state)
  let epoch = state.runGraphEpoch
  proc current(): bool = matchesAccount(state, account) and state.runGraphEpoch == epoch
  if not quiet:
    state.runGraphPage.loading = true
    state.runGraphPage.error = ""
    redraw(kxi)
  try:
    let reply = await getRunGraph("/traces?limit=" & $shownRuns)
    if not current(): return
    if not reply.ok: raise newException(ValueError, "The recorded runs could not be read. Try again in a moment.")
    state.runGraphPage.runs = parseRunGraph(decodeJson(reply.body))
    state.runGraphPage.loaded = true
  except CatchableError as exc:
    if current():
      state.runGraphPage.error = exc.msg
      state.runGraphPage.loaded = false
      state.runGraphPage.runs = RunGraphRead()
  finally:
    if current():
      state.runGraphPage.loading = false
      follow(state)
    redraw(kxi)

proc refreshRunEdges(state: AppState) {.async.} =
  ## Without them the graph still shows the way each run took, so a failure needs no message.
  if state.runGraphPage.edges.len > 0: return
  let account = accountContext(state)
  try:
    let reply = await getRunGraph("")
    if reply.ok and matchesAccount(state, account):
      state.runGraphPage.edges = parseRunEdges(decodeJson(reply.body))
      redraw(kxi)
  except CatchableError:
    discard

proc openRunGraph*(state: AppState) =
  setActiveView(state, viewRunGraph)
  discard refreshRuns(state)
  discard refreshRunEdges(state)

proc downloadRun*(state: AppState, jobId: string) {.async.} =
  ## Save one request's steps as OpenTelemetry data (OTLP/JSON), which any OpenTelemetry viewer opens.
  if not state.auth.authenticated or state.runGraphPage.exporting or not isJobId(jobId): return
  let account = accountContext(state)
  state.runGraphPage.exporting = true
  state.runGraphPage.error = ""
  redraw(kxi)
  try:
    let reply = await getRunGraph("/otlp?job_id=" & jobId)
    if not matchesAccount(state, account): return
    if not reply.ok:
      raise newException(ValueError, "The OpenTelemetry data could not be downloaded. Try again in a moment.")
    downloadText(cstring("janus-run-" & jobId & ".otlp.json"), cstring(reply.body), "application/json")
  except CatchableError as exc:
    if matchesAccount(state, account): state.runGraphPage.error = exc.msg
  finally:
    if matchesAccount(state, account): state.runGraphPage.exporting = false
    redraw(kxi)

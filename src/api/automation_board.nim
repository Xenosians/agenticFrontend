## The owner's Automation board (SRS 2.0 FR-141, slice 1) through Phoenix: read the board, pause, resume, undo.
## Phoenix takes the account from the session; the AI answers only for the account its owner automation belongs to.
import std/[asyncjs, jsfetch, jsheaders, json]
from std/httpcore import HttpGet, HttpPost
import ../config/runtime_config
import http_call

type AutomationBoardError* = object of ValueError
  status*: int
  code*: string    ## the server's fixed word: automation_owner_only, automation_undo_refused, ...
  reason*: string  ## an undo refusal's reason: not_found, no_undo, already_undone, not_serving

proc boardError(body: string, status: int): ref AutomationBoardError =
  result = newException(AutomationBoardError, "Automation board request failed (HTTP " & $status & ").")
  result.status = status
  try:
    let data = decodeJson(body)
    if data.kind == JObject:
      if data.hasKey("error") and data["error"].kind == JString: result.code = data["error"].getStr
      if data.hasKey("reason") and data["reason"].kind == JString: result.reason = data["reason"].getStr
  except CatchableError: discard

proc fetchAutomationBoard*(): Future[JsonNode] {.async.} =
  let response = await sendRequest(frontendConfig.backendBaseUrl & "/api/v1/automation",
    newFetchOptions(metod = HttpGet, credentials = fcInclude, mode = fmCors))
  if not response.ok: raise boardError(response.body, response.status)
  return decodeJson(response.body)

proc postAutomation(command: string, payload: JsonNode, csrf: string): Future[JsonNode] {.async.} =
  ## Sent once: a pause, resume or undo whose answer is lost is read back from the board, never resent.
  let headers = newHeaders()
  headers["Content-Type"] = "application/json"
  headers["X-CSRF-Token"] = csrf
  let response = await sendRequest(frontendConfig.backendBaseUrl & "/api/v1/automation/" & command,
    newFetchOptions(metod = HttpPost, credentials = fcInclude, mode = fmCors, headers = headers,
                    body = cstring($payload)))
  if not response.ok: raise boardError(response.body, response.status)
  return decodeJson(response.body)

proc pauseAutomation*(reason, csrf: string): Future[JsonNode] =
  postAutomation("pause", %*{"reason": reason}, csrf)

proc resumeAutomation*(csrf: string): Future[JsonNode] =
  postAutomation("resume", newJObject(), csrf)

proc undoAutomaticAction*(actionId, csrf: string): Future[JsonNode] =
  postAutomation("undo", %*{"action_id": actionId}, csrf)

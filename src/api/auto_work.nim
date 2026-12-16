## The owner's ticket Auto-work queue through Phoenix: read it, change its switches, add or act on one entry.
## Phoenix takes the account from the session; the AI answers only for the machine owner.
import std/[asyncjs, jsfetch, jsheaders, json]
from std/httpcore import HttpGet, HttpPost
import ../config/runtime_config
import http_call

type AutoWorkError* = object of ValueError
  status*: int
  code*: string     ## the server's fixed word: ticket_queue_owner_only, ticket_already_queued, ...
  message*: string  ## the AI's own fixed sentence for that refusal, when it sent one

proc autoWorkFailure(body: string, status: int): ref AutoWorkError =
  result = newException(AutoWorkError, "Auto-work request failed (HTTP " & $status & ").")
  result.status = status
  try:
    let data = decodeJson(body)
    if data.kind == JObject:
      if data.hasKey("error") and data["error"].kind == JString: result.code = data["error"].getStr
      if data.hasKey("message") and data["message"].kind == JString: result.message = data["message"].getStr
  except CatchableError: discard

proc fetchAutoWork*(): Future[JsonNode] {.async.} =
  let response = await sendRequest(frontendConfig.backendBaseUrl & "/api/v1/ticket-queue",
    newFetchOptions(metod = HttpGet, credentials = fcInclude, mode = fmCors))
  if not response.ok: raise autoWorkFailure(response.body, response.status)
  return decodeJson(response.body)

proc postAutoWork*(path: string, payload: JsonNode, csrf: string): Future[JsonNode] {.async.} =
  ## Sent once: a change whose answer is lost is read back from the queue, never resent.
  let headers = newHeaders()
  headers["Content-Type"] = "application/json"
  headers["X-CSRF-Token"] = csrf
  let response = await sendRequest(frontendConfig.backendBaseUrl & "/api/v1/ticket-queue/" & path,
    newFetchOptions(metod = HttpPost, credentials = fcInclude, mode = fmCors, headers = headers,
                    body = cstring($payload)))
  if not response.ok: raise autoWorkFailure(response.body, response.status)
  return decodeJson(response.body)

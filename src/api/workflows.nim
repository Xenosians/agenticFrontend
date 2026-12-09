import std/[asyncjs, jsfetch, jsheaders, json, uri]
from std/httpcore import HttpMethod, HttpGet, HttpPost, HttpPut, HttpDelete
import ../config/runtime_config
import http_call
import workflow_errors

export workflowError

type WorkflowReply* = object
  status*: int
  data*: JsonNode

proc workflowPath(id = "", suffix = ""): string =
  result = frontendConfig.backendBaseUrl & "/api/v1/workflows"
  if id.len > 0: result &= "/" & encodeUrl(id, usePlus = false)
  result &= suffix

proc send(url: string, verb: HttpMethod, csrf = "", payload: JsonNode = nil): Future[JsonNode] {.async.} =
  let headers = newHeaders()
  if payload != nil: headers["Content-Type"] = "application/json"
  if csrf.len > 0: headers["X-CSRF-Token"] = csrf
  let options = if payload == nil:
      newFetchOptions(metod = verb, credentials = fcInclude, mode = fmCors, headers = headers)
    else:
      newFetchOptions(metod = verb, credentials = fcInclude, mode = fmCors, headers = headers,
                      body = cstring($payload))
  let response = await sendRequest(url, options)
  if not response.ok: raise newException(ValueError, workflowError(response.status, response.body))
  return decodeJson(response.body)

proc listWorkflows*(): Future[JsonNode] = send(workflowPath(), HttpGet)
proc getWorkflow*(id: string): Future[JsonNode] = send(workflowPath(id), HttpGet)
proc listWorkflowRuns*(id: string): Future[JsonNode] = send(workflowPath(id, "/runs"), HttpGet)

proc saveWorkflow*(id: string, payload: JsonNode, csrf: string): Future[JsonNode] =
  if id.len == 0: send(workflowPath(), HttpPost, csrf, payload)
  else: send(workflowPath(id), HttpPut, csrf, payload)

proc archiveWorkflow*(id: string, csrf: string): Future[JsonNode] = send(workflowPath(id), HttpDelete, csrf)

proc runWorkflow*(id: string, payload: JsonNode, csrf: string): Future[JsonNode] =
  send(workflowPath(id, "/runs"), HttpPost, csrf, payload)

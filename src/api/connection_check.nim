## Checks for saving a model connection, in the browser, before anything is sent (owner report 4 Dec 2026: three
## OpenCode saves were refused because the model had no provider/ prefix, and the page only said "Extension request
## rejected."). The AI service checks again and stays authoritative; this only names the field to fix first.
##
## parseRefusal reads the server's refusal: a stable code, the field it names (only a known form field) and its
## message. Any other body becomes one plain sentence, never raw text.
import std/[json, strutils, uri]

type
  FieldProblem* = object
    field*: string     ## "" when nothing is wrong
    message*: string

  Refusal* = object
    code*, field*, message*: string

const
  HarnessExample* = "openrouter/openrouter/free"
  RefusalFallback* = "The server refused this change. Check the fields and try again."
  KnownFields = ["name", "backend", "model", "url", "api_key", "api_format", "provider_id", "source",
                 "store_version",
                 "answer_max_tokens", "custom_instructions", "networking_inference", "reference_passages",
                 "reasoning_effort",
                 "thinking_mode", "provider_tokens_per_minute", "provider_requests_per_minute",
                 "admission_max_wait_seconds", "request_timeout_seconds", "retry_attempts", "retry_wait_seconds",
                 "text", "triggers", "description", "always", "body", "client_id", "client_secret", "token_id",
                 "token_secret", "server_name", "verify_tls"]

proc problem(field, message: string): FieldProblem = FieldProblem(field: field, message: message)

proc harnessIdentifierOk*(model: string): bool =
  ## provider/model: a lowercase provider id, a slash, then a non-empty model id.
  let text = model.strip()
  let slash = text.find('/')
  if slash <= 0 or slash == text.high: return false
  for character in text[0 ..< slash]:
    if character notin {'a'..'z', '0'..'9', '_', '-'}: return false
  true

proc modelConnectionProblem*(name, backend, model, url: string, source = ""): FieldProblem =
  ## The first field that keeps this connection from saving, with what to write instead.
  if name.strip().len == 0:
    return problem("name", "Give the connection a name.")
  if backend == "local" and source == "folder" and model.strip().len == 0:
    return problem("model", "Enter the model folder's path on the AI server.")
  if backend == "local" and source == "store" and model.strip().len == 0:
    return problem("model", "Choose a model from the model store.")
  if model.strip().len == 0:
    return problem("model", "Enter the model identifier.")
  if backend in ["pi", "opencode"] and not harnessIdentifierOk(model):
    return problem("model", "OpenCode and Pi need the model as provider/model, for example " &
                   HarnessExample & ".")
  if backend == "http":
    let text = url.strip()
    if text.len == 0:
      return problem("url", "Enter the API base URL, for example https://openrouter.ai/api/v1.")
    let parsed = parseUri(text)
    if parsed.scheme notin ["https", "http"] or parsed.hostname.len == 0:
      return problem("url", "The API base URL starts with https://, for example https://openrouter.ai/api/v1.")
    if parsed.username.len > 0 or parsed.password.len > 0 or parsed.query.len > 0 or parsed.anchor.len > 0:
      return problem("url", "Enter the API base URL without a user name, password, query or fragment.")
  FieldProblem()

proc parseRefusal*(body: string): Refusal =
  ## The server's refusal: {"detail": {"code", "field"?, "message"}} or {"detail": "message"}.
  result = Refusal(message: RefusalFallback)
  var parsed: JsonNode
  try:
    parsed = parseJson(body)
  except CatchableError, Defect:
    return
  except:
    # In the browser build a malformed body raises a JavaScript error, not a Nim one.
    return
  if parsed.kind != JObject or not parsed.hasKey("detail"): return
  let detail = parsed["detail"]
  if detail.kind == JString and detail.getStr.strip().len > 0:
    result.message = detail.getStr
  elif detail.kind == JObject:
    if detail.hasKey("message") and detail["message"].kind == JString and detail["message"].getStr.len > 0:
      result.message = detail["message"].getStr
    if detail.hasKey("code") and detail["code"].kind == JString:
      result.code = detail["code"].getStr
    if detail.hasKey("field") and detail["field"].kind == JString and detail["field"].getStr in KnownFields:
      result.field = detail["field"].getStr

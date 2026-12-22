## The run graph of one job (owner, 22 Dec 2026: "visualizing why steps of the LLM thinking, hub, multiagent and or
## specialized agents"), read from Phoenix:
##   GET /api/v1/run-graph/traces?job_id=<32 hex>   -> {"enabled": bool, "traces": [janus-run-trace.v1, ...]}
## A trace holds only names, counts, durations, statuses and reason codes (the AI's allowlist); parsing keeps the
## known nodes and fields and drops anything else, so an unknown shape shows less, never something unexpected.
import std/[json, options, strutils]

const runGraphNodes* = ["request", "calculator", "selector", "router", "repair", "target_resolution", "specialist",
  "semantic_guard", "gateway", "approval", "tool", "synthesis", "answer"]

type
  RunStep* = object
    node*, stage*, model*, agent*, tool*, status*, decision*, reason*, outcome*: string
    startedMs*: float
    durationMs*, firstTokenMs*: Option[float]
    inputTokens*, outputTokens*, candidates*, capabilities*: Option[int]
    approvalRequired*, fallback*: bool

  RunTrace* = object
    jobId*, status*, startedAt*: string
    attempt*: int
    durationMs*: float
    truncated*: bool
    steps*: seq[RunStep]

  RunGraphRead* = object
    enabled*: bool
    traces*: seq[RunTrace]

proc str(row: JsonNode, key: string): string =
  if row.kind == JObject and row.hasKey(key) and row[key].kind == JString: row[key].getStr.strip() else: ""

proc num(row: JsonNode, key: string): Option[float] =
  if row.kind == JObject and row.hasKey(key) and row[key].kind in {JInt, JFloat}:
    let value = row[key].getFloat
    if value >= 0: return some(value)
  none(float)

proc count(row: JsonNode, key: string): Option[int] =
  if row.kind == JObject and row.hasKey(key) and row[key].kind == JInt and row[key].getInt >= 0:
    some(row[key].getInt)
  else: none(int)

proc flag(row: JsonNode, key: string): bool =
  row.kind == JObject and row.hasKey(key) and row[key].kind == JBool and row[key].getBool

proc isJobId*(value: string): bool =
  value.len == 32 and value.allCharsInSet({'0'..'9', 'a'..'f'})

proc parseRunGraph*(body: JsonNode): RunGraphRead =
  if body.kind != JObject:
    raise newException(ValueError, "The server answered with an unexpected run graph.")
  result.enabled = flag(body, "enabled")
  if not body.hasKey("traces") or body["traces"].kind != JArray: return
  for row in body["traces"]:
    if str(row, "schema") != "janus-run-trace.v1" or not isJobId(str(row, "job_id")): continue
    var trace = RunTrace(jobId: str(row, "job_id"), status: str(row, "status"), startedAt: str(row, "started_at"),
      attempt: count(row, "attempt").get(0), durationMs: num(row, "duration_ms").get(0.0),
      truncated: flag(row, "truncated"))
    if row.hasKey("spans") and row["spans"].kind == JArray:
      for span in row["spans"]:
        let node = str(span, "node")
        if node notin runGraphNodes: continue
        trace.steps.add(RunStep(node: node, stage: str(span, "stage"), model: str(span, "model"),
          agent: str(span, "agent"), tool: str(span, "tool"), status: str(span, "status"),
          decision: str(span, "decision"), reason: str(span, "reason"), outcome: str(span, "outcome"),
          startedMs: num(span, "started_ms").get(0.0), durationMs: num(span, "duration_ms"),
          firstTokenMs: num(span, "first_token_ms"), inputTokens: count(span, "input_tokens"),
          outputTokens: count(span, "output_tokens"), candidates: count(span, "candidates"),
          capabilities: count(span, "capabilities"), approvalRequired: flag(span, "approval_required"),
          fallback: flag(span, "fallback")))
    result.traces.add(trace)

proc runNodeLabel*(node: string): string =
  case node
  of "request": "Request"
  of "calculator": "Exact calculation"
  of "selector": "Candidate selection"
  of "router": "Hub routing"
  of "repair": "Routing repair"
  of "target_resolution": "Target lookup"
  of "specialist": "Specialist"
  of "semantic_guard": "Intent check"
  of "gateway": "Tool gateway"
  of "approval": "Approval"
  of "tool": "Tool"
  of "synthesis": "Answer writing"
  of "answer": "Answer"
  else: "Step"

proc plural(count: int, one, many: string): string =
  $count & " " & (if count == 1: one else: many)

proc runStepWhy*(step: RunStep): string =
  ## One plain sentence saying what the step decided, from its recorded fields only.
  case step.node
  of "selector":
    if step.fallback: "No confident match; the full catalog was offered"
    elif step.candidates.isSome:
      plural(step.candidates.get, "candidate specialist", "candidate specialists") & ", " &
        plural(step.capabilities.get(0), "capability", "capabilities") & " offered"
    else: "Candidates selected"
  of "repair": "The plan broke the trusted contract; one repair was allowed"
  of "specialist":
    if step.tool.len > 0: (if step.agent.len > 0: step.agent else: "A specialist") & " proposed " & step.tool
    else: (if step.agent.len > 0: step.agent & " reasoned" else: "A specialist reasoned")
  of "semantic_guard":
    (if step.status == "allowed": "Allowed " else: "Refused ") & step.tool &
      (if step.decision.len > 0: " (" & step.decision.replace("_", " ") & ")" else: "")
  of "gateway":
    if step.approvalRequired: step.tool & " needs the owner's approval"
    else: step.tool & ": " & (if step.status.len > 0: step.status.replace("_", " ") else: "checked")
  of "answer": "Finished: " & (if step.status.len > 0: step.status.replace("_", " ") else: "unknown")
  else:
    if step.outcome.len > 0: step.outcome.replace("_", " ") else: ""

proc runTraceTokens*(trace: RunTrace): (int, int) =
  ## Total estimated input and generated tokens over the trace's model steps.
  for step in trace.steps:
    result[0] += step.inputTokens.get(0)
    result[1] += step.outputTokens.get(0)

proc runTraceTokenLabel*(trace: RunTrace): string =
  ## "tokens in N, out M"; a side no step recorded reads "not recorded", never 0 (external models report no
  ## generated-token count).
  var anyIn, anyOut = false
  for step in trace.steps:
    anyIn = anyIn or step.inputTokens.isSome
    anyOut = anyOut or step.outputTokens.isSome
  if not anyIn and not anyOut: return "tokens not recorded"
  let (inputTokens, outputTokens) = runTraceTokens(trace)
  "tokens in " & (if anyIn: $inputTokens else: "not recorded") & ", out " &
    (if anyOut: $outputTokens else: "not recorded")
